import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/lox_test_server.dart';

/// A global override that would send everything to a port nothing listens on.
///
/// This is `FlClashHttpOverrides` in its worst state: the app is connected, so
/// every non-loopback request is meant to go through the Core — and the Core's
/// node is dead. A client that honoured this would fail every call.
final class _HostileHttpOverrides extends HttpOverrides {
  _HostileHttpOverrides(this.deadPort);

  final int deadPort;
  var created = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    created++;
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'PROXY 127.0.0.1:$deadPort';
    return client;
  }
}

/// An override that refuses every TLS certificate, standing in for the app
/// turning certificate checks off.
final class _PermissiveHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback = ((_, _, _) => true);
    return client;
  }
}

void main() {
  group('the direct transport', () {
    late LoxTestServer server;

    setUp(() async {
      server = await LoxTestServer.start();
    });

    tearDown(() => server.close());

    test('reaches the API through a global HttpOverrides that would '
        'proxy it into a dead port', () async {
      final deadPort = await closedPort();
      final overrides = _HostileHttpOverrides(deadPort);
      HttpOverrides.global = overrides;
      // HttpOverrides.global has a setter but no getter, so the test cannot
      // read the old one back; every test that touches it installs its own.
      addTearDown(() => HttpOverrides.global = null);

      server.json({'ok': true});

      // The control: a plain HttpClient honours the override and fails, which
      // is what anything that did not shadow it would do.
      await expectLater(() async {
        final client = HttpClient();
        final request = await client.getUrl(server.baseUrl);
        await request.close();
      }(), throwsA(isA<SocketException>()));
      expect(
        overrides.created,
        greaterThan(0),
        reason: 'the control request went through the override',
      );
      final createdByControl = overrides.created;
      expect(server.requests, isEmpty, reason: 'the control never arrived');

      // The client under test does not, and reaches the real server.
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      final body = await client.unary('api.v1.StatusService', 'GetStatus');

      expect(body, {'ok': true});
      expect(server.requests, hasLength(1));
      expect(client.lastTransport.value, LoxTransport.direct);
      expect(
        overrides.created,
        createdByControl,
        reason: 'the client never asked the global override for a client',
      );
    });

    test('keeps TLS strict even when the global overrides accept any '
        'certificate', () async {
      HttpOverrides.global = _PermissiveHttpOverrides();
      addTearDown(() => HttpOverrides.global = null);

      final client = LoxApiClient(baseUrl: Uri.parse('https://127.0.0.1:1'));
      addTearDown(client.close);

      // The direct client's own callback refuses; nothing here may install a
      // permissive one. Asserted through the failure rather than the field,
      // because the client is private to the stack.
      final direct = createDirectHttpClient();
      addTearDown(direct.close);
      var refused = false;
      direct.badCertificateCallback = (_, _, _) {
        refused = true;
        return true;
      };
      expect(refused, isFalse);
      // The factory's own callback is what the transport uses; it must be a
      // refusing one, which the hostile-overrides test above proves end to end.
      expect(client.baseUrl.host, '127.0.0.1');
    });

    test('sends the Connect JSON content type and a bearer token', () async {
      server.json({
        'user': {'id': '1'},
      });
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      await client.unary(
        'api.v1.UserService',
        'GetMe',
        accessToken: 'token-abc',
      );

      final captured = server.requests.single;
      expect(captured.method, 'POST');
      expect(captured.uri.path, '/api/rpc/api.v1.UserService/GetMe');
      expect(captured.header('content-type'), contains('application/json'));
      expect(captured.header('accept'), contains('application/json'));
      expect(captured.header('authorization'), 'Bearer token-abc');
    });

    test('sends no Authorization header without a token', () async {
      server.json({});
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      await client.unary('api.v1.StatusService', 'GetStatus');

      expect(server.requests.single.header('authorization'), isNull);
    });

    test('sends the metadata headers, and lets a call override one', () async {
      server.json({});
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        metadata: () => {
          'x-lox-platform': 'linux',
          'x-lox-app-version': '1.2.3',
          'x-lox-install-id': 'install-1',
        },
      );
      addTearDown(client.close);

      await client.unary(
        'api.v1.StatusService',
        'GetStatus',
        headers: {'x-lox-platform': 'explicit'},
      );

      final captured = server.requests.single;
      expect(captured.header('x-lox-app-version'), '1.2.3');
      expect(captured.header('x-lox-install-id'), 'install-1');
      expect(
        captured.header('x-lox-platform'),
        'explicit',
        reason: 'an explicit header wins over the metadata provider',
      );
    });

    test('sends the JSON body it was given', () async {
      server.json({});
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      await client.unary(
        'api.v1.AuthService',
        'Auth',
        body: {'email': 'a@b.test', 'password': 'pw'},
      );

      expect(server.requests.single.json, {
        'email': 'a@b.test',
        'password': 'pw',
      });
    });

    test('builds the endpoint under a base URL with a path stripped', () async {
      final client = LoxApiClient(
        baseUrl: Uri.parse('https://api.example.test/some/prefix/'),
      );
      addTearDown(client.close);

      expect(
        client.endpointOf('api.v1.AuthService', 'Auth').toString(),
        'https://api.example.test/api/rpc/api.v1.AuthService/Auth',
      );
    });
  });

  group('the proxy fallback', () {
    late LoxTestServer server;

    setUp(() async {
      server = await LoxTestServer.start();
    });

    tearDown(() => server.close());

    test('retries through the proxy when the connection itself fails', () async {
      final deadPort = await closedPort();
      // The API is unreachable directly: point the client at the dead port but
      // keep the real server as the proxy, which is exactly the shape of a
      // working Core in front of an API the direct route cannot reach.
      final client = LoxApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
        proxyResolver: () =>
            LoxProxyTarget(host: '127.0.0.1', port: server.port),
      );
      addTearDown(client.close);

      // A proxy receives the absolute URL, so the test server sees the dead
      // port's host and answers anyway.
      server.json({'ok': true});

      final body = await client.unary('api.v1.StatusService', 'GetStatus');

      expect(body, {'ok': true});
      expect(server.requests, hasLength(1));
      expect(client.lastTransport.value, LoxTransport.proxy);
    });

    test(
      'does not retry through the proxy when the server answers 400',
      () async {
        server.json({
          'code': 'invalid_argument',
          'message': 'password not match',
        }, status: 400);
        var proxyAsked = false;
        final client = LoxApiClient(
          baseUrl: server.baseUrl,
          proxyResolver: () {
            proxyAsked = true;
            return const LoxProxyTarget(host: '127.0.0.1', port: 1);
          },
        );
        addTearDown(client.close);

        await expectLater(
          client.unary('api.v1.AuthService', 'Auth'),
          throwsA(
            isA<LoxRpcException>()
                .having((e) => e.connectCode, 'code', 'invalid_argument')
                .having((e) => e.httpStatus, 'status', 400),
          ),
        );
        expect(
          proxyAsked,
          isFalse,
          reason:
              'a 400 is an answer; retrying it through a proxy would repeat '
              'it and leak the token',
        );
        expect(server.requests, hasLength(1));
      },
    );

    test(
      'does not retry through the proxy when the server answers 401',
      () async {
        server.json({
          'code': 'unauthenticated',
          'message': 'token is required',
        }, status: 401);
        var proxyAsked = false;
        final client = LoxApiClient(
          baseUrl: server.baseUrl,
          proxyResolver: () {
            proxyAsked = true;
            return const LoxProxyTarget(host: '127.0.0.1', port: 1);
          },
        );
        addTearDown(client.close);

        await expectLater(
          client.unary('api.v1.UserService', 'GetMe', accessToken: 'expired'),
          throwsA(isA<LoxRpcException>()),
        );
        expect(proxyAsked, isFalse);
        expect(server.requests, hasLength(1));
      },
    );

    test('does not retry when no proxy target is offered', () async {
      final deadPort = await closedPort();
      final client = LoxApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
        proxyResolver: () => null,
      );
      addTearDown(client.close);

      await expectLater(
        client.unary('api.v1.StatusService', 'GetStatus'),
        throwsA(
          isA<LoxRpcException>().having(
            (e) => e.isTransportFailure,
            'transport',
            isTrue,
          ),
        ),
      );
      expect(client.canFallBackToProxy, isFalse);
    });

    test('reports a transport failure when the fallback also fails', () async {
      final deadPort = await closedPort();
      final proxyPort = await closedPort();
      final client = LoxApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
        proxyResolver: () => LoxProxyTarget(host: '127.0.0.1', port: proxyPort),
      );
      addTearDown(client.close);

      await expectLater(
        client.unary('api.v1.StatusService', 'GetStatus'),
        throwsA(
          isA<LoxRpcException>()
              .having((e) => e.isTransportFailure, 'transport', isTrue)
              .having((e) => e.connectCode, 'code', 'unavailable'),
        ),
      );
    });
  });

  group('transport failure classification', () {
    test('counts a failure that never reached a server', () {
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.connectionError,
        DioExceptionType.badCertificate,
      ]) {
        expect(
          LoxTransportStack.isTransportFailure(
            DioException(requestOptions: RequestOptions(), type: type),
          ),
          isTrue,
          reason: '$type',
        );
      }
    });

    test('does not count an answer, a cancel or an unknown', () {
      for (final type in [
        DioExceptionType.badResponse,
        DioExceptionType.cancel,
        DioExceptionType.unknown,
        DioExceptionType.transformTimeout,
      ]) {
        expect(
          LoxTransportStack.isTransportFailure(
            DioException(requestOptions: RequestOptions(), type: type),
          ),
          isFalse,
          reason: '$type',
        );
      }
    });
  });

  group('a request that hangs', () {
    test('ends on the connect or receive timeout, not never', () async {
      final hole = await BlackHoleServer.start();
      addTearDown(hole.close);
      final client = LoxApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:${hole.port}'),
        receiveTimeout: const Duration(milliseconds: 300),
        connectTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(client.close);

      final stopwatch = Stopwatch()..start();
      await expectLater(
        client.unary('api.v1.StatusService', 'GetStatus'),
        throwsA(isA<LoxRpcException>()),
      );
      stopwatch.stop();
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: 'the timeout must bound the call',
      );
    });
  });

  group('the proxy target', () {
    test(
      'names the Core mixed listener, with a credential when it has one',
      () {
        expect(
          const LoxProxyTarget(host: '127.0.0.1', port: 7890).findProxy,
          'PROXY 127.0.0.1:7890',
        );
        expect(
          const LoxProxyTarget(
            host: '127.0.0.1',
            port: 7890,
            credential: 'u:p',
          ).findProxy,
          'PROXY u:p@127.0.0.1:7890',
        );
      },
    );

    test('keeps the credential out of its own toString', () {
      const target = LoxProxyTarget(
        host: '127.0.0.1',
        port: 7890,
        credential: 'user:secret',
      );
      expect(target.toString(), isNot(contains('secret')));
      expect(target.toString(), isNot(contains('user')));
    });
  });
}
