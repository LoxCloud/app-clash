import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/lox_test_server.dart';

/// The 401 → refresh → retry contract Stage 3 builds its single-flight refresh
/// on. Only the hook's shape is covered here; the token store and the
/// concurrency guard belong to Stage 3.
void main() {
  late LoxTestServer server;

  setUp(() async {
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  test('asks the hook once and retries with the token it returns', () async {
    var calls = 0;
    server.on((uri) => uri.path.endsWith('/GetMe'), (request, captured) {
      calls++;
      if (captured.header('authorization') == 'Bearer stale') {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"token expired"}',
        );
        return;
      }
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"user":{"id":"1"}}');
    });

    var refreshes = 0;
    final client = LoxApiClient(
      baseUrl: server.baseUrl,
      refresh: () async {
        refreshes++;
        return 'fresh';
      },
    );
    addTearDown(client.close);

    final body = await client.unary(
      'api.v1.UserService',
      'GetMe',
      accessToken: 'stale',
    );

    expect(body, {
      'user': {'id': '1'},
    });
    expect(refreshes, 1);
    expect(calls, 2);
    expect(server.requests.first.header('authorization'), 'Bearer stale');
    expect(server.requests.last.header('authorization'), 'Bearer fresh');
  });

  test('gives up when the hook returns null', () async {
    server.json({
      'code': 'unauthenticated',
      'message': 'token expired',
    }, status: 401);
    var refreshes = 0;
    final client = LoxApiClient(
      baseUrl: server.baseUrl,
      refresh: () async {
        refreshes++;
        return null;
      },
    );
    addTearDown(client.close);

    await expectLater(
      client.unary('api.v1.UserService', 'GetMe', accessToken: 'stale'),
      throwsA(
        isA<LoxRpcException>().having(
          (e) => e.connectCode,
          'code',
          'unauthenticated',
        ),
      ),
    );
    expect(refreshes, 1);
    expect(server.requests, hasLength(1));
  });

  test(
    'retries only once, so a hook that returns a bad token cannot loop',
    () async {
      server.json({
        'code': 'unauthenticated',
        'message': 'still bad',
      }, status: 401);
      var refreshes = 0;
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        refresh: () async {
          refreshes++;
          return 'also-bad';
        },
      );
      addTearDown(client.close);

      await expectLater(
        client.unary('api.v1.UserService', 'GetMe', accessToken: 'stale'),
        throwsA(isA<LoxRpcException>()),
      );
      expect(refreshes, 1);
      expect(server.requests, hasLength(2));
    },
  );

  test('does not refresh when the failure is a transport one', () async {
    final deadPort = await closedPort();
    var refreshes = 0;
    final client = LoxApiClient(
      baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
      refresh: () async {
        refreshes++;
        return 'fresh';
      },
    );
    addTearDown(client.close);

    await expectLater(
      client.unary('api.v1.UserService', 'GetMe', accessToken: 'stale'),
      throwsA(isA<LoxRpcException>()),
    );
    expect(
      refreshes,
      0,
      reason: 'a dead connection says nothing about the token',
    );
  });

  test('does not refresh a plain invalid_argument', () async {
    server.json({
      'code': 'invalid_argument',
      'message': 'password not match',
    }, status: 400);
    var refreshes = 0;
    final client = LoxApiClient(
      baseUrl: server.baseUrl,
      refresh: () async {
        refreshes++;
        return 'fresh';
      },
    );
    addTearDown(client.close);

    await expectLater(
      client.unary('api.v1.AuthService', 'Auth'),
      throwsA(isA<LoxRpcException>()),
    );
    expect(refreshes, 0);
  });

  test('without a hook, a 401 is reported as it came', () async {
    server.json({
      'code': 'unauthenticated',
      'message': 'token is required',
    }, status: 401);
    final client = LoxApiClient(baseUrl: server.baseUrl);
    addTearDown(client.close);

    await expectLater(
      client.unary('api.v1.UserService', 'GetMe'),
      throwsA(isA<LoxRpcException>()),
    );
    expect(server.requests, hasLength(1));
  });
}
