import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/lox_test_server.dart';

Headers _headers({Map<String, String> values = const {}}) {
  final headers = Headers();
  for (final MapEntry(:key, :value) in values.entries) {
    headers.set(key, value);
  }
  return headers;
}

LoxRpcException _parse(
  Object? data, {
  int? status = 400,
  Map<String, String> headers = const {},
}) => loxExceptionFromResponse(
  statusCode: status,
  headers: _headers(values: headers),
  data: data,
);

void main() {
  group('a Connect JSON error body', () {
    test('carries the code and the message', () {
      final error = _parse({
        'code': 'invalid_argument',
        'message': 'password not match',
      });

      expect(error.connectCode, 'invalid_argument');
      expect(error.message, 'password not match');
      expect(error.bizCode, isNull);
      expect(error.httpStatus, 400);
    });

    test('reads X-Biz-Code from the headers', () {
      final error = _parse(
        {'code': 'invalid_argument', 'message': 'password not match'},
        headers: {'x-biz-code': '1002'},
      );

      expect(error.bizCode, 1002);
    });

    test('reads the business code from a debug ErrorInfo', () {
      final error = _parse({
        'code': 'invalid_argument',
        'message': 'no such order',
        'details': [
          {
            'type': 'google.rpc.ErrorInfo',
            'value': '',
            'debug': {
              'reason': 'BIZ_1005',
              'domain': 'go.orx.me/lox',
              'metadata': {'code': '1005'},
            },
          },
        ],
      });

      expect(error.bizCode, 1005);
      expect(error.errorReason, 'BIZ_1005');
      expect(error.errorDomain, 'go.orx.me/lox');
    });

    test('falls back to the reason when the metadata has no code', () {
      final error = _parse({
        'code': 'invalid_argument',
        'message': 'x',
        'details': [
          {
            'type': 'google.rpc.ErrorInfo',
            'debug': {'reason': 'BIZ_1007', 'domain': 'go.orx.me/lox'},
          },
        ],
      });

      expect(error.bizCode, 1007);
    });

    test('reads a base64 value when the server sends no debug form', () {
      final info = encodeErrorInfo(
        reason: 'BIZ_1003',
        metadata: {'code': '1003'},
      );
      final error = _parse({
        'code': 'permission_denied',
        'message': 'plan required',
        'details': [
          {'type': 'google.rpc.ErrorInfo', 'value': base64.encode(info)},
        ],
      });

      expect(error.bizCode, 1003);
      expect(error.errorReason, 'BIZ_1003');
      expect(error.errorDomain, 'go.orx.me/lox');
      expect(error.connectCode, 'permission_denied');
    });

    test('prefers the header over the ErrorInfo', () {
      final error = _parse(
        {
          'code': 'invalid_argument',
          'message': 'x',
          'details': [
            {
              'type': 'google.rpc.ErrorInfo',
              'debug': {
                'reason': 'BIZ_1005',
                'metadata': {'code': '1005'},
              },
            },
          ],
        },
        headers: {'x-biz-code': '1002'},
      );

      expect(error.bizCode, 1002);
    });

    test('keeps both when header and ErrorInfo agree', () {
      final error = _parse(
        {
          'code': 'invalid_argument',
          'message': 'x',
          'details': [
            {
              'type': 'google.rpc.ErrorInfo',
              'debug': {
                'reason': 'BIZ_1002',
                'metadata': {'code': '1002'},
              },
            },
          ],
        },
        headers: {'x-biz-code': '1002'},
      );

      expect(error.bizCode, 1002);
      expect(error.errorReason, 'BIZ_1002');
    });

    test('treats unauthenticated as an auth failure', () {
      final error = _parse({
        'code': 'unauthenticated',
        'message': 'token is required',
      }, status: 401);

      expect(error.isAuthFailure, isTrue);
    });

    test('keeps the redacted internal error the server sends', () {
      final error = _parse({
        'code': 'internal',
        'message': 'internal error',
      }, status: 500);

      expect(error.connectCode, 'internal');
      expect(error.message, 'internal error');
    });

    test('keeps a code it does not know', () {
      final error = _parse({
        'code': 'some_future_code',
        'message': 'from a newer backend',
      });

      expect(error.connectCode, 'some_future_code');
    });
  });

  group('a body that is not a Connect error', () {
    test('reads JSON that is not Connect-shaped by its HTTP status', () {
      final error = _parse({'unexpected': true}, status: 401);

      expect(error.connectCode, 'unauthenticated');
      expect(error.bizCode, isNull);
      expect(error.message, 'HTTP 401');
    });

    test('reads a body that is not JSON at all', () {
      final error = _parse('<html>502 Bad Gateway</html>', status: 502);

      expect(error.connectCode, 'unavailable');
      expect(error.message, 'HTTP 502');
    });

    test('reads an empty body', () {
      final error = _parse('', status: 404);

      expect(error.connectCode, 'unimplemented');
      expect(error.message, 'HTTP 404');
    });

    test('reads a JSON string body', () {
      final error = _parse(jsonEncode({'code': 'not_found', 'message': 'x'}));

      expect(error.connectCode, 'not_found');
      expect(error.message, 'x');
    });
  });

  group('a transport failure', () {
    test('is marked as one, with a code from the failure kind', () {
      final error = loxExceptionFromDio(
        DioException(
          requestOptions: RequestOptions(path: 'https://api.test/x'),
          type: DioExceptionType.connectionError,
        ),
      );

      expect(error.isTransportFailure, isTrue);
      expect(error.connectCode, 'unavailable');
      expect(error.httpStatus, isNull);
    });

    test('maps a timeout to deadline_exceeded', () {
      final error = loxExceptionFromDio(
        DioException(
          requestOptions: RequestOptions(path: '/x'),
          type: DioExceptionType.connectionTimeout,
        ),
      );

      expect(error.connectCode, 'deadline_exceeded');
      expect(error.isTransportFailure, isTrue);
    });
  });

  group('an exception never shows a credential', () {
    test('a token in the message is redacted', () {
      const error = LoxRpcException(
        connectCode: 'invalid_argument',
        message:
            'bad request for https://api.test/sub?passwd=s3cret&x=1 with '
            'Authorization: Bearer abcdefghijklmnop',
      );

      expect(error.toString(), isNot(contains('s3cret')));
      expect(error.toString(), isNot(contains('abcdefghijklmnop')));
      expect(error.toString(), contains('«redacted»'));
    });

    test('a JWT is redacted', () {
      const token =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.'
          'abcdefghijklmnopqrstuvwxyz';
      const error = LoxRpcException(
        connectCode: 'unauthenticated',
        message: 'token $token was rejected',
      );

      expect(error.toString(), isNot(contains(token)));
    });

    test('the describe form names the codes but not the message', () {
      const error = LoxRpcException(
        connectCode: 'invalid_argument',
        message: 'secret-bearing text',
        bizCode: 1002,
        httpStatus: 400,
      );

      expect(error.describe, contains('invalid_argument'));
      expect(error.describe, contains('1002'));
      expect(error.describe, isNot(contains('secret-bearing')));
    });

    test('redactLoxSecrets leaves ordinary text alone', () {
      expect(
        redactLoxSecrets('the server answered 400 for /api/rpc/x'),
        'the server answered 400 for /api/rpc/x',
      );
    });
  });

  group('reading it from a real response', () {
    late LoxTestServer server;

    setUp(() async {
      server = await LoxTestServer.start();
    });

    tearDown(() => server.close());

    test('a 400 with X-Biz-Code arrives as a LoxRpcException', () async {
      server.json(
        {'code': 'invalid_argument', 'message': 'password not match'},
        status: 400,
        headers: {'x-biz-code': '1002'},
      );
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      final error = await client
          .unary('api.v1.AuthService', 'Auth')
          .then<Object?>((value) => value)
          .catchError((Object error) => error);

      expect(error, isA<LoxRpcException>());
      final rpc = error as LoxRpcException;
      expect(rpc.connectCode, 'invalid_argument');
      expect(rpc.bizCode, 1002);
      expect(rpc.httpStatus, 400);
      expect(rpc.isTransportFailure, isFalse);
    });

    test('the base64 ErrorInfo form arrives through a real response', () async {
      server.json({
        'code': 'permission_denied',
        'message': 'plan required',
        'details': [
          {
            'type': 'google.rpc.ErrorInfo',
            'value': base64.encode(
              encodeErrorInfo(reason: 'BIZ_1003', metadata: {'code': '1003'}),
            ),
          },
        ],
      }, status: 403);
      final client = LoxApiClient(baseUrl: server.baseUrl);
      addTearDown(client.close);

      final error = await client
          .unary('api.v1.ProxyOrderService', 'GetProxyOrderList')
          .then<Object?>((value) => value)
          .catchError((Object error) => error);

      expect(error, isA<LoxRpcException>());
      expect((error as LoxRpcException).bizCode, 1003);
      expect(error.errorDomain, 'go.orx.me/lox');
    });
  });
}
