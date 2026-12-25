import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/lox_test_server.dart';

LoxAuthRepository _auth(LoxTestServer server, LoxTokenStore store) {
  return LoxAuthRepository(
    client: LoxApiClient(baseUrl: server.baseUrl),
    store: store,
  );
}

const _authResponse =
    '{"token":"access-1","refreshToken":"refresh-1",'
    '"expiredAt":"4070908800","refreshTokenExpiredAt":"4070908800"}';

void main() {
  late LoxTestServer server;

  setUp(() async {
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  group('logging in', () {
    test('a password alone stores the session and reads the user', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {
          'id': '7',
          'email': 'a@b.test',
          'name': 'Ada',
          'money': '12.5',
          'is2faEnabled': true,
        },
      });

      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect(result, isA<LoxLoginSuccess>());
      final success = result as LoxLoginSuccess;
      expect(success.session.accessToken, 'access-1');
      expect(success.user?.email, 'a@b.test');
      expect(success.user?.displayName, 'Ada');
      expect(success.user?.money, 12.5);
      expect(success.user?.is2faEnabled, isTrue);
      expect(auth.isLoggedIn, isTrue);
      expect((await store.read())?.accessToken, 'access-1');
      expect((await store.read())?.refreshToken, 'refresh-1');
    });

    test('sends the credentials in the body, with no token yet', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      await auth.login(email: '  a@b.test  ', password: 'pw');

      final captured = server.requests.first;
      expect(captured.uri.path, '/api/rpc/api.v1.AuthService/Auth');
      expect(captured.json, {'email': 'a@b.test', 'password': 'pw'});
      expect(captured.header('authorization'), isNull);
    });

    test('sends no mfaCode when none was given', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      await auth.login(email: 'a@b.test', password: 'pw', mfaCode: '');

      expect(server.requests.first.json.containsKey('mfaCode'), isFalse);
    });

    test('stores nothing when the server answers without a session', () async {
      server.json({'message': 'ok'});
      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect(result, isA<LoxLoginFailed>());
      expect((result as LoxLoginFailed).failure, LoxAuthFailure.unavailable);
      expect(auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });
  });

  group('2FA', () {
    test('a missing code switches to the TOTP step', () async {
      server.json({
        'code': 'invalid_argument',
        'message': '2fa code is required',
      }, status: 400);
      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect(result, isA<LoxLoginNeedsTwoFactor>());
      expect(auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });

    test('a wrong code keeps the caller on the TOTP step', () async {
      server.json({
        'code': 'invalid_argument',
        'message': 'invalid 2fa code',
      }, status: 400);
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      final result = await auth.login(
        email: 'a@b.test',
        password: 'pw',
        mfaCode: '000000',
      );

      expect(result, isA<LoxLoginFailed>());
      expect(
        (result as LoxLoginFailed).failure,
        LoxAuthFailure.invalidTwoFactorCode,
      );
    });

    test('the right code completes the login', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, captured) {
        request.response.headers.contentType = ContentType.json;
        if (captured.json['mfaCode'] != '123456') {
          request.response.statusCode = 400;
          request.response.write(
            '{"code":"invalid_argument","message":"invalid 2fa code"}',
          );
          return;
        }
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });

      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);

      final result = await auth.login(
        email: 'a@b.test',
        password: 'pw',
        mfaCode: '123456',
      );

      expect(result, isA<LoxLoginSuccess>());
      expect(server.requests.first.json['mfaCode'], '123456');
      expect(auth.isLoggedIn, isTrue);
      expect((await store.read())?.accessToken, 'access-1');
    });

    test('a business code wins over the message when one appears', () async {
      // The backend has no bizCode for 2FA yet; this pins the precedence so a
      // future one needs no client change.
      server.json({
        'code': 'invalid_argument',
        'message': '2fa code is required',
        'details': [
          {
            'type': 'google.rpc.ErrorInfo',
            'debug': {
              'reason': 'BIZ_1002',
              'metadata': {'code': '1002'},
            },
          },
        ],
      }, status: 400);
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect(
        (result as LoxLoginFailed).failure,
        LoxAuthFailure.badCredentials,
        reason:
            'bizCode 1002 is the credential failure, and it outranks the '
            'message',
      );
    });
  });

  group('the other login failures', () {
    test('a wrong password is reported as bad credentials', () async {
      server.json({
        'code': 'invalid_argument',
        'message': 'password not match',
      }, status: 400);
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'nope');

      expect((result as LoxLoginFailed).failure, LoxAuthFailure.badCredentials);
    });

    test('rate limiting is reported as such', () async {
      server.json({
        'code': 'invalid_argument',
        'message': 'too many requests',
      }, status: 400);
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect((result as LoxLoginFailed).failure, LoxAuthFailure.rateLimited);
    });

    test('an unreachable backend is reported as unavailable', () async {
      final deadPort = await closedPort();
      final auth = LoxAuthRepository(
        client: LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:$deadPort')),
        store: InMemoryLoxTokenStore(),
      );
      addTearDown(auth.dispose);

      final result = await auth.login(email: 'a@b.test', password: 'pw');

      expect((result as LoxLoginFailed).failure, LoxAuthFailure.unavailable);
    });
  });

  group('logging out', () {
    test('sends both tokens in the body, not as a bearer header', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      server.on((uri) => uri.path.endsWith('/Logout'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"message":"logout success"}');
      });

      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);
      await auth.login(email: 'a@b.test', password: 'pw');

      await auth.logout();

      final logout = server.requests.last;
      expect(logout.uri.path, '/api/rpc/api.v1.AuthService/Logout');
      expect(logout.json['token'], 'access-1');
      expect(logout.json['refreshToken'], 'refresh-1');
      expect(
        logout.header('authorization'),
        isNull,
        reason: 'the backend reads the token from the body',
      );
      expect(auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });

    test('clears locally even when the backend call fails', () async {
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      server.json({
        'code': 'invalid_argument',
        'message': 'token is required',
      }, status: 400);

      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);
      await auth.login(email: 'a@b.test', password: 'pw');

      await auth.logout();

      expect(auth.isLoggedIn, isFalse);
      expect(auth.user, isNull);
      expect(await store.read(), isNull);
      expect(store.clears, greaterThan(0));
    });

    test('clears locally when the backend is unreachable', () async {
      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      await auth.login(email: 'a@b.test', password: 'pw');
      await server.close();

      await auth.logout();

      expect(auth.isLoggedIn, isFalse);
      expect(await store.read(), isNull);
    });

    test('runs every registered hook, even when one throws', () async {
      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);
      server.on((uri) => uri.path.endsWith('/Auth'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(_authResponse);
      });
      server.json({
        'user': {'id': '1', 'email': 'a@b.test'},
      });
      await auth.login(email: 'a@b.test', password: 'pw');

      final ran = <String>[];
      auth.addLogoutHook(() async {
        ran.add('first');
        throw StateError('this hook is broken');
      });
      auth.addLogoutHook(() async => ran.add('second'));

      await auth.logout();

      expect(ran, [
        'first',
        'second',
      ], reason: 'a broken hook must not stop the rest, nor the cleanup');
      expect(auth.isLoggedIn, isFalse);
    });

    test('a removed hook does not run', () async {
      final auth = _auth(server, InMemoryLoxTokenStore());
      addTearDown(auth.dispose);
      var ran = false;
      final remove = auth.addLogoutHook(() async => ran = true);
      remove();

      await auth.logout();

      expect(ran, isFalse);
    });

    test('logging out with no session still clears the store', () async {
      final store = InMemoryLoxTokenStore();
      final auth = _auth(server, store);
      addTearDown(auth.dispose);

      await auth.logout();

      expect(auth.isLoggedIn, isFalse);
      expect(store.clears, 1);
      expect(server.requests, isEmpty, reason: 'nothing to tell the backend');
    });
  });
}
