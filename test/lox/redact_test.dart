import 'dart:typed_data';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('redacting a subscription URL', () {
    test('drops the whole query, so passwd never appears', () {
      final url = Uri.parse(
        'https://api.loxcloud.com/api/v1/sub/clash/9001?passwd=s3cret&x=1',
      );

      final redacted = redactLoxUrl(url);

      expect(redacted, 'https://api.loxcloud.com/api/v1/sub/clash/9001');
      expect(redacted, isNot(contains('s3cret')));
      expect(redacted, isNot(contains('passwd')));
    });

    test('keeps a URL without a query as it is', () {
      final url = Uri.parse('https://api.loxcloud.com/api/v1/sub/clash/9001');

      expect(redactLoxUrl(url), url.toString());
    });

    test('drops a fragment too', () {
      final url = Uri.parse('https://a.test/sub#section');

      expect(redactLoxUrl(url), 'https://a.test/sub');
    });

    test('works from text, and redacts what is not a URL', () {
      expect(
        redactLoxUrlString('https://a.test/sub?passwd=abc'),
        'https://a.test/sub',
      );
      expect(redactLoxUrlString('passwd=abc'), 'passwd=$loxRedacted');
    });
  });

  group('redacting secrets in text', () {
    test('hides every credential query parameter', () {
      for (final name in [
        'passwd',
        'password',
        'token',
        'access_token',
        'refresh_token',
        'api_key',
        'secret',
      ]) {
        final text = 'GET https://a.test/x?$name=leaked&y=1';
        final redacted = redactLoxSecrets(text);

        expect(redacted, isNot(contains('leaked')), reason: name);
        expect(redacted, contains('$name=$loxRedacted'), reason: name);
        expect(redacted, contains('y=1'), reason: 'the rest stays readable');
      }
    });

    test('hides an Authorization header value', () {
      final redacted = redactLoxSecrets(
        'Authorization: Bearer abcdefghijklmnop',
      );

      expect(redacted, isNot(contains('abcdefghijklmnop')));
      expect(redacted, contains(loxRedacted));
    });

    test('hides a bare bearer token', () {
      final redacted = redactLoxSecrets(
        'retrying with bearer 0123456789abcdef',
      );

      expect(redacted, isNot(contains('0123456789abcdef')));
    });

    test('hides a JWT', () {
      const token =
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.'
          'abcdefghijklmnopqrstuvwxyz';
      final redacted = redactLoxSecrets('token was $token');

      expect(redacted, isNot(contains(token)));
      expect(redacted, contains(loxRedacted));
    });

    test('leaves ordinary text alone', () {
      for (final text in [
        'the server answered 400 for /api/rpc/api.v1.AuthService/Auth',
        'sync finished with 2 orders',
        '',
        'https://api.loxcloud.com/api/v1/sub/clash/9001',
      ]) {
        expect(redactLoxSecrets(text), text, reason: text);
      }
    });

    test('redacts several credentials in one line', () {
      final redacted = redactLoxSecrets(
        'GET https://a.test/s?passwd=one&token=two with '
        'Authorization: Bearer three',
      );

      for (final secret in ['one', 'two', 'three']) {
        expect(redacted, isNot(contains(secret)), reason: secret);
      }
    });
  });

  group('a draft never prints its URL', () {
    test('the toString redacts the passwd parameter', () {
      final draft = LoxProfileDraft(
        orderId: '9001',
        label: 'Standard',
        url: Uri.parse('https://a.test/sub?passwd=s3cret'),
        subscription: const LoxSubscriptionForTest().value,
      );

      expect(draft.toString(), isNot(contains('s3cret')));
      expect(draft.toString(), contains('9001'));
    });
  });

  group('the web panel URLs', () {
    test('default to panel.loxcloud.com', () {
      expect(defaultWebBaseUrl, 'https://panel.loxcloud.com');
      expect(
        resolveWebBaseUrl(),
        Uri.parse('https://panel.loxcloud.com'),
        reason: 'no --dart-define in this test run',
      );
    });

    test('append the three paths the account section links to', () {
      final base = Uri.parse('https://panel.loxcloud.com');

      expect(
        LoxWebPage.dashboard.resolve(base).toString(),
        'https://panel.loxcloud.com/dashboard',
      );
      expect(
        LoxWebPage.orders.resolve(base).toString(),
        'https://panel.loxcloud.com/orders',
      );
      expect(
        LoxWebPage.tickets.resolve(base).toString(),
        'https://panel.loxcloud.com/tickets',
      );
    });

    test('read a custom base, stripping a trailing slash and a path', () {
      expect(
        parseWebBaseUrl('https://panel.example.test/'),
        Uri.parse('https://panel.example.test'),
      );
      expect(
        parseWebBaseUrl('https://panel.example.test/ignored'),
        Uri.parse('https://panel.example.test'),
      );
      expect(
        LoxWebPage.orders
            .resolve(Uri.parse('https://panel.example.test'))
            .toString(),
        'https://panel.example.test/orders',
      );
    });

    test('refuse anything that is not an http(s) host', () {
      expect(parseWebBaseUrl('panel.example.test'), isNull);
      expect(parseWebBaseUrl('ftp://panel.example.test'), isNull);
      expect(parseWebBaseUrl('https://'), isNull);
      expect(parseWebBaseUrl('https://u:p@panel.example.test'), isNull);
      expect(parseWebBaseUrl(''), isNull);
      expect(parseWebBaseUrl(null), isNull);
    });
  });
}

/// A convenience so the draft test does not need to build a Uint8List inline.
final class LoxSubscriptionForTest {
  const LoxSubscriptionForTest();

  LoxSubscription get value =>
      LoxSubscription(bytes: _emptyBytes, info: const SubscriptionInfo());
}

final _emptyBytes = Uint8List(0);
