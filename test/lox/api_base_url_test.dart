import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('reading a base URL', () {
    test('accepts http and https, with or without a port', () {
      expect(
        parseApiBaseUrl('https://api.loxcloud.com'),
        Uri.parse('https://api.loxcloud.com'),
      );
      expect(
        parseApiBaseUrl('http://127.0.0.1:8080'),
        Uri.parse('http://127.0.0.1:8080'),
      );
    });

    test('strips a trailing slash so the two spellings agree', () {
      expect(
        parseApiBaseUrl('https://api.loxcloud.com/'),
        parseApiBaseUrl('https://api.loxcloud.com'),
      );
    });

    test('drops a path, because every endpoint is appended to /api/rpc', () {
      expect(
        parseApiBaseUrl('https://api.loxcloud.com/some/prefix'),
        Uri.parse('https://api.loxcloud.com'),
      );
    });

    test('trims surrounding whitespace', () {
      expect(
        parseApiBaseUrl('  https://api.loxcloud.com  '),
        Uri.parse('https://api.loxcloud.com'),
      );
    });

    test('refuses another scheme', () {
      expect(parseApiBaseUrl('ftp://api.loxcloud.com'), isNull);
      expect(parseApiBaseUrl('api.loxcloud.com'), isNull);
      expect(parseApiBaseUrl('file:///etc/passwd'), isNull);
    });

    test('refuses a URL with no host', () {
      expect(parseApiBaseUrl('https://'), isNull);
      expect(parseApiBaseUrl('https:///path'), isNull);
    });

    test('refuses credentials in the URL rather than dropping them', () {
      // Dropping them would leave someone wondering why their token never
      // arrived, so an unusable value is refused outright.
      expect(parseApiBaseUrl('https://user:pw@api.loxcloud.com'), isNull);
    });

    test('is null for null or empty', () {
      expect(parseApiBaseUrl(null), isNull);
      expect(parseApiBaseUrl(''), isNull);
      expect(parseApiBaseUrl('   '), isNull);
    });
  });

  group('resolving the base URL', () {
    test('the runtime value wins', () {
      final runtime = Uri.parse('https://staging.loxcloud.com');
      expect(resolveApiBaseUrl(runtime: runtime), runtime);
    });

    test('falls back to the default when nothing is configured', () {
      // This test runs without LOX_API_BASE_URL defined, which is how a
      // release build that sets nothing behaves.
      expect(
        resolveApiBaseUrl(),
        Uri.parse(defaultApiBaseUrl),
        reason: 'the default is the documented https://api.loxcloud.com',
      );
      expect(defaultApiBaseUrl, 'https://api.loxcloud.com');
    });
  });

  group('client metadata', () {
    test('names the app version, the platform and the install id', () {
      final metadata = defaultClientMetadata(
        appVersion: '1.2.3',
        installId: 'install-1',
        platform: 'linux',
      );

      expect(metadata['x-lox-app-version'], '1.2.3');
      expect(metadata['x-lox-platform'], 'linux');
      expect(metadata['x-lox-install-id'], 'install-1');
    });

    test('omits what it does not have, and always names the platform', () {
      final metadata = defaultClientMetadata(platform: 'android');

      expect(metadata.keys, ['x-lox-platform']);
      expect(metadata['x-lox-platform'], 'android');
    });

    test('carries no credential, whatever it is given', () {
      final metadata = defaultClientMetadata(
        appVersion: '1.2.3',
        installId: 'install-1',
        platform: 'linux',
      );

      for (final value in metadata.values) {
        expect(value.toLowerCase(), isNot(contains('bearer')));
        expect(value.toLowerCase(), isNot(contains('token')));
      }
    });

    test('mergeMetadata lets an explicit header win, in any case', () {
      final merged = mergeMetadata(
        () => {'x-lox-platform': 'linux', 'x-lox-app-version': '1.0.0'},
        {'X-Lox-Platform': 'explicit'},
      );

      expect(merged['X-Lox-Platform'], 'explicit');
      expect(merged['x-lox-app-version'], '1.0.0');
      expect(
        merged.keys.where((key) => key.toLowerCase() == 'x-lox-platform'),
        hasLength(1),
      );
    });

    test('mergeMetadata with no provider keeps the headers it was given', () {
      expect(mergeMetadata(null, {'a': 'b'}), {'a': 'b'});
    });
  });
}
