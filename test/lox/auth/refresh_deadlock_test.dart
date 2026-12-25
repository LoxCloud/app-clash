import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/lox_test_server.dart';

/// The production wiring: `LoxApiClient`'s refresh hook *is* the auth
/// repository's single-flight refresh.
///
/// That is where the deadlock lived. `RefreshToken` is the call that performs a
/// refresh, so if it may itself trigger one it ends up awaiting the very future
/// it is running inside — and the backend answers `unauthenticated` for a dead
/// refresh token, which is exactly when the session must be torn down.
void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  /// Builds the real production graph: client whose refresh is the repository's.
  ({LoxAuthRepository auth, LoxApiClient client}) wire({
    required LoxTokenStore store,
  }) {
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
    return (auth: auth, client: client);
  }

  LoxSession liveSession() => LoxSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiredAt: DateTime.utc(2099),
    refreshTokenExpiredAt: DateTime.utc(2099),
  );

  group('RefreshToken answered unauthenticated', () {
    test(
      'does not deadlock, clears the session, and asks exactly once',
      () async {
        var refreshCalls = 0;
        server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
          refreshCalls++;
          request.response.statusCode = 401;
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            '{"code":"unauthenticated","message":"invalid or expired token"}',
          );
        });
        final store = InMemoryLoxTokenStore(liveSession());
        final wired = wire(store: store);
        await wired.auth.restore();
        expect(wired.auth.isLoggedIn, isTrue);

        // The whole point: this must return, not hang.
        final renewed = await wired.auth.refresh().timeout(
          const Duration(seconds: 5),
        );

        expect(renewed, isNull);
        expect(refreshCalls, 1, reason: 'one attempt, no recursion');
        expect(wired.auth.isLoggedIn, isFalse);
        expect(await store.read(), isNull, reason: 'the keystore is cleared');
        expect(store.clears, greaterThan(0));
      },
    );

    test('a protected call surfaces the failure instead of hanging', () async {
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"invalid or expired token"}',
        );
      });
      server.on((uri) => uri.path.endsWith('/GetMe'), (request, _) {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"token expired"}',
        );
      });
      final store = InMemoryLoxTokenStore(liveSession());
      final wired = wire(store: store);
      await wired.auth.restore();

      final user = await wired.auth.loadUser().timeout(
        const Duration(seconds: 5),
      );

      expect(user, isNull);
      expect(wired.auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });

    test('a rejected login does not try to refresh', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"password not match"}',
        );
      });
      var refreshCalls = 0;
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        refreshCalls++;
        request.response.write('{}');
      });
      final wired = wire(store: InMemoryLoxTokenStore());

      final result = await wired.auth
          .login(email: 'a@b.test', password: 'pw')
          .timeout(const Duration(seconds: 5));

      expect(result, isA<LoxLoginFailed>());
      expect(
        refreshCalls,
        0,
        reason: 'Auth has no token to renew, so it must not trigger a refresh',
      );
    });

    test('logout does not try to refresh', () async {
      var refreshCalls = 0;
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        refreshCalls++;
        request.response.write('{}');
      });
      server.on((uri) => uri.path.endsWith('/Logout'), (request, _) {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"token is required"}',
        );
      });
      final store = InMemoryLoxTokenStore(liveSession());
      final wired = wire(store: store);
      await wired.auth.restore();

      await wired.auth.logout().timeout(const Duration(seconds: 5));

      expect(refreshCalls, 0);
      expect(wired.auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });
  });

  group('a protected call whose token expired', () {
    test('refreshes once and retries, through the same lock', () async {
      var refreshCalls = 0;
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        refreshCalls++;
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
      final store = InMemoryLoxTokenStore(liveSession());
      final wired = wire(store: store);
      await wired.auth.restore();

      final user = await wired.auth.loadUser().timeout(
        const Duration(seconds: 5),
      );

      expect(user?.email, 'a@b.test');
      expect(
        refreshCalls,
        1,
        reason: 'the client retried once; loadUser must not add a second round',
      );
      expect((await store.read())?.accessToken, 'access-2');
    });
  });

  group('a transport failure during refresh', () {
    test('keeps the session rather than logging the user out', () async {
      final deadPort = await closedPort();
      late final LoxAuthRepository auth;
      final client = LoxApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
        refresh: () async {
          final session = await auth.refresh();
          return session?.accessToken;
        },
      );
      final store = InMemoryLoxTokenStore(liveSession());
      auth = LoxAuthRepository(client: client, store: store);
      addTearDown(auth.dispose);
      addTearDown(client.close);

      await auth.restore();
      final renewed = await auth.refresh().timeout(const Duration(seconds: 5));

      expect(renewed, isNull);
      expect(auth.isLoggedIn, isTrue);
      expect(await store.read(), isNotNull);
    });
  });

  group('the client', () {
    test('never refreshes when told not to', () async {
      var refreshCalls = 0;
      server.json({'code': 'unauthenticated', 'message': 'nope'}, status: 401);
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        refresh: () async {
          refreshCalls++;
          return 'access-2';
        },
      );
      addTearDown(client.close);

      await expectLater(
        client.unary(
          'api.v1.AuthService',
          'RefreshToken',
          body: {'refreshToken': 'r'},
          allowRefresh: false,
        ),
        throwsA(isA<LoxRpcException>()),
      );
      expect(refreshCalls, 0);
    });

    test('refreshes by default', () async {
      var refreshCalls = 0;
      var calls = 0;
      server.on((uri) => uri.path.endsWith('/GetMe'), (request, _) {
        calls++;
        request.response.headers.contentType = ContentType.json;
        if (calls == 1) {
          request.response.statusCode = 401;
          request.response.write(
            '{"code":"unauthenticated","message":"expired"}',
          );
          return;
        }
        request.response.write('{"user":{"id":"1","email":"a@b.test"}}');
      });
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        refresh: () async {
          refreshCalls++;
          return 'access-2';
        },
      );
      addTearDown(client.close);

      final body = await client.unary(
        'api.v1.UserService',
        'GetMe',
        accessToken: 'access-1',
      );

      expect(body['user'], isNotNull);
      expect(refreshCalls, 1);
    });
  });
}
