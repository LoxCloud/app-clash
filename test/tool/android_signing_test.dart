import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/src/package/android_signing.dart';
import '../../tool/src/package/steps.dart';

Matcher _refuses(String text) => throwsA(
  isA<PackageError>().having(
    (error) => error.message,
    'message',
    contains(text),
  ),
);

void main() {
  group('missing signing parts', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('android_signing');
      Directory(p.join(root.path, 'android/app')).createSync(recursive: true);
    });
    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, String text) =>
        File(p.join(root.path, path)).writeAsStringSync(text);

    test('name everything an unsigned checkout lacks', () {
      expect(missingSigningParts(root.path), [
        'android/app/keystore.jks',
        'storePassword',
        'keyAlias',
        'keyPassword',
      ]);
    });

    test('count a blank value as missing', () {
      write('android/app/keystore.jks', 'key');
      write(
        'android/local.properties',
        'sdk.dir=/sdk\nstorePassword=a=b\nkeyAlias=c\nkeyPassword=\n',
      );
      expect(missingSigningParts(root.path), ['keyPassword']);
    });
  });

  group('the debug key', () {
    const none = ['keystore.jks', 'storePassword', 'keyAlias', 'keyPassword'];

    bool resolve(
      List<String> missing, {
      String env = 'pre',
      bool allow = false,
    }) => resolveDebugSigning(missing, env: env, allowDebugSigning: allow);

    test('signs only a build that asks for it', () {
      expect(resolve(const []), isFalse);
      expect(resolve(const [], allow: true), isFalse);
      expect(resolve(none, allow: true), isTrue);
      expect(() => resolve(none), _refuses('--allow-debug-signing'));
    });

    test('never signs a stable build or stands in for a partial setup', () {
      expect(
        () => resolve(none, env: 'stable', allow: true),
        _refuses('stable'),
      );
      expect(
        () => resolve(['keyAlias'], allow: true),
        _refuses('incomplete: no keyAlias'),
      );
    });
  });

  group('a built APK', () {
    final digest = 'ab' * 32;

    void check(
      String applicationId, {
      bool debugSigned = false,
      String? expected,
      List<String>? certificates,
    }) => checkApkIdentity(
      'app.apk',
      (applicationId: applicationId, certificates: certificates ?? [digest]),
      debugSigned: debugSigned,
      expectedCertificate: expected,
    );

    test('is read from apksigner and aapt2', () {
      final identity = parseApkIdentity(
        certificates:
            'Signer #1 certificate DN: CN=X\n'
            'Signer #1 certificate SHA-256 digest: $digest\n'
            'Signer #1 certificate SHA-1 digest: ${'cd' * 20}\n',
        packageName: 'com.loxcloud.clash\n',
      );
      expect(identity.applicationId, androidApplicationId);
      expect(identity.certificates, [digest]);
    });

    test('carries the application id of its key', () {
      check('com.loxcloud.clash');
      check('com.loxcloud.clash.dev', debugSigned: true);
      expect(
        () => check('com.loxcloud.clash.dev'),
        _refuses('not com.loxcloud'),
      );
      expect(
        () => check('com.loxcloud.clash', debugSigned: true),
        _refuses('.dev'),
      );
    });

    test('is signed by the expected certificate, once', () {
      check('com.loxcloud.clash', expected: ('AB:' * 32).substring(0, 95));
      expect(
        () => check('com.loxcloud.clash', expected: 'cd' * 32),
        _refuses('not by $signingCertificateVariable'),
      );
      expect(
        () => check('com.loxcloud.clash', certificates: const []),
        _refuses('0 signing certificates'),
      );
    });
  });
}
