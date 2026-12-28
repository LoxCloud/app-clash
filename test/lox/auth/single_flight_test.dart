import 'dart:io';

import 'dart:async';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/lox_test_server.dart';

/// A session that has not expired, so only the backend's answers decide.
LoxSession _liveSession({
  String access = 'access-1',
  String refresh = 'refresh-1',
}) {
  return LoxSession(
    accessToken: access,
    refreshToken: refresh,
    expiredAt: DateTime.utc(2099),
    refreshTokenExpiredAt: DateTime.utc(2099),
  );
}

LoxAuthRepository _repository({
  required LoxTestServer server,
  required LoxTokenStore store,
  DateTime Function()? now,
}) {
  return LoxAuthRepository(
    client: LoxApiClient(baseUrl: server.baseUrl),
    store: store,
    now: now,
  );
}

void main() {
  late LoxTestServer server;

  setUp(() async {
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  group('single-flight refresh', () {
    test('five concurrent refreshes make one RefreshToken call', () async {
      var refreshCalls = 0;
      // Gate the answer so all five callers are inside refresh() before it
      // resolves; without the lock each would send its own request.
      final gate = Completer<void>();
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (
        request,
        captured,
      ) async {
        refreshCalls++;
        await gate.future;
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"token":"access-2","refreshToken":"refresh-2",'
          '"expiredAt":"4070908800","refreshTokenExpiredAt":"4070908800"}',
        );
      });

      final store = InMemoryLoxTokenStore(_liveSession());
      final auth = _repository(server: server, store: store);
      addTearDown(auth.dispose);
      await auth.restore();

      final futures = List.generate(5, (_) => auth.refresh());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      gate.complete();
      final results = await Future.wait(futures);

      expect(
        refreshCalls,
        1,
        reason:
            'the backend deletes the old refresh token on first use, so a '
            'second call would fail and log the user out',
      );
      for (final session in results) {
        expect(session?.accessToken, 'access-2');
      }
      expect((await store.read())?.accessToken, 'access-2');
      expect((await store.read())?.refreshToken, 'refresh-2');
    });

    test('a refresh already in flight is shared, not repeated', () async {
      var calls = 0;
      final gate = Completer<void>();
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (
        request,
        _,
      ) async {
        calls++;
        await gate.future;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"token":"a2","refreshToken":"r2","expiredAt":"4070908800"}',
        );
      });
      final auth = _repository(
        server: server,
        store: InMemoryLoxTokenStore(_liveSession()),
      );
      addTearDown(auth.dispose);
      await auth.restore();

      final first = auth.refresh();
      final second = auth.refresh();
      gate.complete();
      await Future.wait([first, second]);

      expect(calls, 1);
    });

    test('a later refresh is a new call once the first settled', () async {
      var calls = 0;
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        calls++;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"token":"a$calls","refreshToken":"r$calls"}');
      });
      final auth = _repository(
        server: server,
        store: InMemoryLoxTokenStore(_liveSession()),
      );
      addTearDown(auth.dispose);
      await auth.restore();

      await auth.refresh();
      await auth.refresh();

      expect(calls, 2, reason: 'the lock is per flight, not permanent');
    });
  });

  group('five protected calls that all see 401', () {
    test('share one refresh and all retry with the new token', () async {
      var refreshes = 0;
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        refreshes++;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"token":"access-2","refreshToken":"refresh-2",'
          '"expiredAt":"4070908800","refreshTokenExpiredAt":"4070908800"}',
        );
      });
      server.on((uri) => uri.path.endsWith('/GetMe'), (request, captured) {
        request.response.headers.contentType = ContentType.json;
        if (captured.header('authorization') == 'Bearer access-1') {
          request.response.statusCode = 401;
          request.response.write(
            '{"code":"unauthenticated","message":"token expired"}',
          );
          return;
        }
        request.response.write('{"user":{"id":"1","email":"a@b.test"}}');
      });

      final store = InMemoryLoxTokenStore(_liveSession());
      // The production wiring: the client's refresh hook is the repository's
      // single-flight refresh. Without it a 401 could not be renewed at all,
      // which is what the client's retry depends on.
      late final LoxAuthRepository auth;
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        refresh: () async {
          final session = await auth.refresh();
          return session?.accessToken;
        },
      );
      auth = LoxAuthRepository(client: client, store: store);
      addTearDown(auth.dispose);
      addTearDown(client.close);
      await auth.restore();

      // Each caller asks for a user; the first 401 starts the refresh and the
      // other four wait on it.
      final results = await Future.wait(
        List.generate(5, (_) => auth.loadUser()),
      );

      expect(refreshes, 1, reason: 'all five shared one flight');
      for (final user in results) {
        expect(user?.email, 'a@b.test');
      }
      final getMeCalls = server.requests
          .where((request) => request.uri.path.endsWith('/GetMe'))
          .toList();
      expect(
        getMeCalls.where((r) => r.header('authorization') == 'Bearer access-1'),
        hasLength(greaterThanOrEqualTo(1)),
      );
      expect(
        getMeCalls.where((r) => r.header('authorization') == 'Bearer access-2'),
        hasLength(greaterThanOrEqualTo(1)),
        reason: 'the calls retried with the renewed token',
      );
    });
  });

  group('a refresh the backend refuses', () {
    for (final (name, code) in [
      (
        'invalid_argument, which is what it sends for a used-up token',
        'invalid_argument',
      ),
      ('unauthenticated', 'unauthenticated'),
    ]) {
      test('ends the session on $name', () async {
        server.json({
          'code': code,
          'message': 'invalid or expired refresh token',
        }, status: 400);
        final store = InMemoryLoxTokenStore(_liveSession());
        final auth = _repository(server: server, store: store);
        addTearDown(auth.dispose);
        await auth.restore();

        final renewed = await auth.refresh();

        expect(renewed, isNull);
        expect(auth.isLoggedIn, isFalse);
        expect(auth.session, isNull);
        expect(await store.read(), isNull, reason: 'the keystore is cleared');
        expect(store.clears, greaterThan(0));
      });
    }

    test('does not loop: one refused refresh makes exactly one call', () async {
      server.json({
        'code': 'invalid_argument',
        'message': 'invalid or expired token',
      }, status: 400);
      final auth = _repository(
        server: server,
        store: InMemoryLoxTokenStore(_liveSession()),
      );
      addTearDown(auth.dispose);
      await auth.restore();

      await auth.refresh();
      await auth.refresh();

      expect(
        server.requests.where((r) => r.uri.path.endsWith('/RefreshToken')),
        hasLength(1),
        reason: 'the second call finds no session and stops',
      );
    });

    test('keeps the session when the network failed', () async {
      final deadPort = await closedPort();
      final store = InMemoryLoxTokenStore(_liveSession());
      final auth = LoxAuthRepository(
        client: LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:$deadPort')),
        store: store,
      );
      addTearDown(auth.dispose);

      // restore() finds a live access token, so it does not refresh yet.
      await auth.restore();
      final renewed = await auth.refresh();

      expect(renewed, isNull);
      expect(
        auth.isLoggedIn,
        isTrue,
        reason: 'a dead connection says nothing about the token',
      );
      expect(await store.read(), isNotNull);
    });
  });

  group('restore at startup', () {
    test(
      'refreshes an expired access token before reporting the user',
      () async {
        server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            '{"token":"fresh","refreshToken":"r2",'
            '"expiredAt":"4070908800","refreshTokenExpiredAt":"4070908800"}',
          );
        });
        server.json({
          'user': {'id': '1', 'email': 'a@b.test'},
        });

        final expired = LoxSession(
          accessToken: 'stale',
          refreshToken: 'refresh-1',
          expiredAt: DateTime.utc(2000),
          refreshTokenExpiredAt: DateTime.utc(2099),
        );
        final store = InMemoryLoxTokenStore(expired);
        final auth = _repository(server: server, store: store);
        addTearDown(auth.dispose);

        final user = await auth.restore();

        expect(user?.email, 'a@b.test');
        expect(auth.session?.accessToken, 'fresh');
        expect(
          server.requests.where((r) => r.uri.path.endsWith('/RefreshToken')),
          hasLength(1),
        );
      },
    );

    test('drops a session whose refresh token already expired', () async {
      final expired = LoxSession(
        accessToken: 'a',
        refreshToken: 'r',
        expiredAt: DateTime.utc(2000),
        refreshTokenExpiredAt: DateTime.utc(2000),
      );
      final store = InMemoryLoxTokenStore(expired);
      final auth = _repository(server: server, store: store);
      addTearDown(auth.dispose);

      expect(await auth.restore(), isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
      expect(server.requests, isEmpty, reason: 'no point asking the backend');
    });

    test('is a no-op when nothing is stored', () async {
      final store = InMemoryLoxTokenStore();
      final auth = _repository(server: server, store: store);
      addTearDown(auth.dispose);

      expect(await auth.restore(), isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(server.requests, isEmpty);
    });
  });

  group('the launch gate reads the keystore without a request', () {
    test('answers the stored session and sends nothing', () async {
      final store = InMemoryLoxTokenStore(_liveSession());
      final auth = _repository(server: server, store: store);
      addTearDown(auth.dispose);

      expect(await auth.peekStoredSession(), isNotNull);
      expect(server.requests, isEmpty);
      expect(
        auth.isLoggedIn,
        isFalse,
        reason: 'the token is not made usable before restore runs',
      );
    });

    test('answers nothing when nothing is stored', () async {
      final auth = _repository(server: server, store: InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      expect(await auth.peekStoredSession(), isNull);
      expect(server.requests, isEmpty);
    });

    test('answers nothing for a session whose refresh token expired', () async {
      final store = InMemoryLoxTokenStore(
        LoxSession(
          accessToken: 'a',
          refreshToken: 'r',
          expiredAt: DateTime.utc(2000),
          refreshTokenExpiredAt: DateTime.utc(2000),
        ),
      );
      final auth = _repository(server: server, store: store);
      addTearDown(auth.dispose);

      expect(await auth.peekStoredSession(), isNull);
    });

    test('a keystore that cannot be read leaves the gate closed', () async {
      final auth = LoxAuthRepository(
        client: LoxApiClient(baseUrl: server.baseUrl),
        store: _BrokenStore(),
      );
      addTearDown(auth.dispose);

      expect(await auth.peekStoredSession(), isNull);
    });
  });
}

class _BrokenStore implements LoxTokenStore {
  @override
  Future<LoxSession?> read() => Future.error(StateError('keystore gone'));

  @override
  Future<void> write(LoxSession session) async {}

  @override
  Future<void> clear() async {}
}
