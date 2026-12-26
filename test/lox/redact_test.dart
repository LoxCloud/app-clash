import 'dart:typed_data';

import 'package:fl_clash/common/link.dart';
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

  group('a deep link shown to the user', () {
    const secret = 's3cret-value';

    test('drops the query of the subscription url it carries', () {
      final link =
          'clash://install-config?url='
          '${Uri.encodeQueryComponent('https://api.loxcloud.com/api/v1/sub/clash/9001?passwd=$secret')}';

      final redacted = redactLinkText(link);

      expect(redacted, isNot(contains(secret)));
      expect(redacted, isNot(contains('passwd')));
      expect(
        redacted,
        contains('https://api.loxcloud.com/api/v1/sub/clash/9001'),
        reason: 'the reader still sees which subscription the link is for',
      );
      expect(
        redacted,
        startsWith('clash://install-config?url='),
        reason: 'the link still reads as the link that arrived',
      );
    });

    test('drops a nested url that was not percent-encoded', () {
      final redacted = redactLinkText(
        'clash://install-config?url=https://a.test/sub?passwd=$secret',
      );

      expect(redacted, isNot(contains(secret)));
      expect(redacted, isNot(contains('passwd')));
    });

    test('hides an oauth code and state', () {
      final redacted = redactLinkText(
        'lox://oauth/callback?code=authcode123&state=opaque987&error=none',
      );

      expect(redacted, isNot(contains('authcode123')));
      expect(redacted, isNot(contains('opaque987')));
      expect(redacted, contains('code=$linkRedacted'));
      expect(redacted, contains('state=$linkRedacted'));
      expect(
        redacted,
        contains('error=none'),
        reason: 'the error name is not a credential and explains the callback',
      );
    });

    test('hides every credential a subscription url can carry', () {
      for (final name in ['passwd', 'password', 'token', 'access_token']) {
        final redacted = redactLinkText(
          'lox://import?url='
          '${Uri.encodeQueryComponent('https://a.test/sub?$name=$secret')}',
        );

        expect(redacted, isNot(contains(secret)), reason: name);
      }
    });

    test('leaves a link that carries nothing secret readable', () {
      const link = 'clash://install-config?url=https://a.test/a.yaml';

      expect(redactLinkText(link), contains('https://a.test/a.yaml'));
      expect(redactLinkText(link), isNot(contains(linkRedacted)));
    });

    test('drops a bare subscription url query, keeping host and path', () {
      final redacted = redactLinkText(
        'import https://api.loxcloud.com/api/v1/sub/clash/9001?passwd=$secret',
      );

      expect(redacted, isNot(contains(secret)));
      expect(
        redacted,
        contains('https://api.loxcloud.com/api/v1/sub/clash/9001'),
      );
      expect(redacted, isNot(contains('passwd')));
    });

    test('leaves ordinary text alone', () {
      for (final text in [
        '',
        'https://example.com/a.yaml',
        'the link arrived',
        'https://a.test/s?page=2',
      ]) {
        expect(redactLinkText(text), text, reason: text);
      }
    });

    test('keeps a query that names no credential', () {
      const text = 'open https://a.test/sub?page=2&sort=new to read more';

      expect(
        redactLinkText(text),
        text,
        reason: 'a page number is not a subscription credential',
      );
    });

    test('drops a query that names any credential, keeping the path', () {
      for (final name in ['passwd', 'password', 'token', 'access_token']) {
        final redacted = redactLinkText(
          'see https://a.test/sub/clash/9001?$name=$secret&page=2',
        );

        expect(redacted, isNot(contains(secret)), reason: name);
        expect(
          redacted,
          contains('https://a.test/sub/clash/9001'),
          reason: name,
        );
        expect(
          redacted,
          isNot(contains('page=2')),
          reason: 'the other parameters identify the order too',
        );
      }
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
