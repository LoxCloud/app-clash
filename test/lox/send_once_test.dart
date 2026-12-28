import 'dart:async';
import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/lox_test_server.dart';

void main() {
  late LoxTestServer server;

  setUp(() async => server = await LoxTestServer.start());
  tearDown(() => server.close());

  LoxApiClient client({
    Uri? baseUrl,
    LoxProxyTarget? proxy,
    LoxAuthRefresh? refresh,
  }) {
    final client = LoxApiClient(
      baseUrl: baseUrl ?? server.baseUrl,
      proxyResolver: () => proxy,
      refresh: refresh,
      receiveTimeout: const Duration(milliseconds: 300),
    );
    addTearDown(client.close);
    return client;
  }

  int renewals() => server.requests
      .where((request) => request.uri.path.endsWith('/RenewProxyOrder'))
      .length;

  test('a call that times out is not repeated through the proxy', () async {
    final released = Completer<void>();
    addTearDown(released.complete);
    server
      ..on(
        (uri) => uri.path.endsWith('/RenewProxyOrder'),
        (_, _) => released.future,
      )
      ..json(const <String, Object?>{});

    final call = client(
      proxy: LoxProxyTarget(host: '127.0.0.1', port: server.port),
    ).unaryOnce('api.v1.ProxyOrderService', 'RenewProxyOrder');

    await expectLater(
      call,
      throwsA(
        isA<LoxRpcException>().having(
          (error) => error.isOutcomeUnknown,
          'isOutcomeUnknown',
          isTrue,
        ),
      ),
    );
    expect(renewals(), 1);
  });

  test('goes over the proxy when only the proxy reaches the server', () async {
    server.json(const <String, Object?>{});

    await client(
      baseUrl: Uri.parse('http://127.0.0.1:${await closedPort()}'),
      proxy: LoxProxyTarget(host: '127.0.0.1', port: server.port),
    ).unaryOnce('api.v1.ProxyOrderService', 'RenewProxyOrder');

    expect(renewals(), 1);
    expect(server.requests.last.wentThroughProxy, isTrue);
  });

  test('an unreachable server never received the call', () async {
    final call = client(
      baseUrl: Uri.parse('http://127.0.0.1:${await closedPort()}'),
    ).unaryOnce('api.v1.ProxyOrderService', 'RenewProxyOrder');

    await expectLater(
      call,
      throwsA(
        isA<LoxRpcException>()
            .having((error) => error.neverSent, 'neverSent', isTrue)
            .having((error) => error.isOutcomeUnknown, 'unknown', isFalse),
      ),
    );
  });

  test('a rejected token is renewed and the call sent again', () async {
    server
      ..on((uri) => uri.path.endsWith('/HealthCheck'), (request, _) {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{}');
      })
      ..requireBearer('fresh')
      ..json({'success': true});

    final body = await client(refresh: () async => 'fresh').unaryOnce(
      'api.v1.ProxyOrderService',
      'RenewProxyOrder',
      accessToken: 'stale',
    );

    expect(body['success'], isTrue);
    expect(renewals(), 2);
  });

  test('only a refusal proves nothing changed', () {
    LoxRpcException answered(int status, [String code = 'internal']) =>
        LoxRpcException(connectCode: code, message: '', httpStatus: status);

    expect(answered(400).isOutcomeUnknown, isFalse);
    expect(answered(401).isOutcomeUnknown, isFalse);
    expect(answered(500).isOutcomeUnknown, isTrue);
    expect(answered(503).isOutcomeUnknown, isTrue);
    expect(
      answered(501, LoxConnectCode.unimplemented).isOutcomeUnknown,
      isFalse,
    );
  });
}
