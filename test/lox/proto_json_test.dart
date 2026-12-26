import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('int64', () {
    test('reads the string Proto3 JSON writes', () {
      expect(protoInt64('1699999999'), 1699999999);
      expect(protoInt64('0'), 0);
      expect(protoInt64('-1'), -1);
    });

    test('reads a number too, in case the encoder sent one', () {
      expect(protoInt64(42), 42);
      expect(protoInt64(42.0), 42);
    });

    test('reads the largest int64 as text, which a double cannot hold', () {
      expect(protoInt64('9223372036854775807'), 9223372036854775807);
    });

    test('is null for anything else rather than throwing', () {
      expect(protoInt64(null), isNull);
      expect(protoInt64('not a number'), isNull);
      expect(protoInt64(''), isNull);
      expect(protoInt64(1.5), isNull);
      expect(protoInt64({'a': 1}), isNull);
    });
  });

  group('bool', () {
    test('reads a bool and the strings Proto3 JSON may use', () {
      expect(protoBool(true), isTrue);
      expect(protoBool(false), isFalse);
      expect(protoBool('true'), isTrue);
      expect(protoBool('false'), isFalse);
      expect(protoBool(null), isNull);
      expect(protoBool('yes'), isNull);
    });
  });

  group('repeated and nested', () {
    test('treats a missing repeated field as empty', () {
      expect(protoList(null), isEmpty);
      expect(protoList({'a': 1}), isEmpty);
      expect(protoList([1, 2]), [1, 2]);
    });

    test('treats a missing message as empty', () {
      expect(protoMessage(null), isEmpty);
      expect(protoMessage([1]), isEmpty);
      expect(protoMessage({'a': 1}), {'a': 1});
    });

    test('normalises a map with non-string keys', () {
      expect(protoMessage({1: 'a'}), {'1': 'a'});
    });
  });

  group('timestamp', () {
    test('reads the RFC 3339 text a Timestamp is', () {
      expect(
        protoTimestamp('2026-12-20T18:50:29Z'),
        DateTime.utc(2026, 12, 20, 18, 50, 29),
      );
    });

    test('takes a timestamp without an offset as UTC', () {
      expect(
        protoTimestamp('2026-12-20T18:50:29'),
        DateTime.utc(2026, 12, 20, 18, 50, 29),
      );
    });

    test('is null for a missing or unusable one', () {
      expect(protoTimestamp(null), isNull);
      expect(protoTimestamp(''), isNull);
      expect(protoTimestamp('yesterday'), isNull);
      expect(protoTimestamp(1234), isNull);
    });
  });

  group('a response body as the backend writes it', () {
    test('reads camelCase fields and a string int64', () {
      const body = {
        'token': 'access',
        'refreshToken': 'refresh',
        'expiredAt': '1766000000',
        'refreshTokenExpiredAt': '1768000000',
      };

      expect(body['refreshToken'], 'refresh');
      expect(protoInt64(body['expiredAt']), 1766000000);
      expect(protoInt64(body['refreshTokenExpiredAt']), 1768000000);
    });

    test('reads the snake_case a Go tag would produce as absent', () {
      const body = {'refresh_token': 'refresh'};

      // Proto3 JSON would have sent `refreshToken`; reading the Go spelling
      // would silently find nothing, which is why the client reads camelCase.
      expect(body['refreshToken'], isNull);
    });

    test('reads a nested order and its proxy user', () {
      const body = {
        'order': {
          'id': '9001',
          'planId': '3',
          'status': 1,
          'initTime': '1765000000',
          'expireTime': '1767000000',
          'proxyUser': {'u': 'u1', 'd': 'd1', 'transferEnable': '1073741824'},
        },
        'subInfo': {'clash': 'https://sub.test/api/v1/sub/clash/9001'},
      };

      final order = protoMessage(body['order']);
      expect(order['id'], '9001');
      expect(protoInt64(order['status']), 1);
      expect(
        protoInt64(protoMessage(order['proxyUser'])['transferEnable']),
        1073741824,
      );
      expect(
        protoMessage(body['subInfo'])['clash'],
        'https://sub.test/api/v1/sub/clash/9001',
      );
    });

    test('reads the is2faEnabled flag under its JSON name', () {
      const body = {'is2faEnabled': true};

      expect(protoBool(body['is2faEnabled']), isTrue);
    });
  });
}
