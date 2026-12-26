import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// `flutter_secure_storage` needs per-platform configuration that no Dart code
/// can express, and a missing piece fails at runtime on a platform this CI never
/// builds. These assertions pin the pieces a change could quietly drop.
void main() {
  test('the dependency is declared', () {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    final dependencies = pubspec['dependencies'] as YamlMap;

    expect(
      dependencies.keys,
      contains('flutter_secure_storage'),
      reason: 'the session is kept in the platform keystore',
    );
  });

  test('macOS carries the Keychain entitlement', () {
    for (final file in [
      'macos/Runner/DebugProfile.entitlements',
      'macos/Runner/Release.entitlements',
    ]) {
      final source = File(file).readAsStringSync();
      expect(
        source,
        contains('keychain-access-groups'),
        reason: '$file: without it every Keychain read and write fails',
      );
      expect(source, contains(r'$(AppIdentifierPrefix)com.loxcloud.clash'));
    }
  });

  test('Linux packages depend on libsecret', () {
    for (final (file, package) in [
      ('linux/packaging/deb/make_config.yaml', 'libsecret-1-0'),
      ('linux/packaging/rpm/make_config.yaml', 'libsecret'),
    ]) {
      final config = loadYaml(File(file).readAsStringSync()) as YamlMap;
      expect(
        config['dependencies'] ?? config['requires'],
        contains(package),
        reason: '$file: the keystore backend needs it at runtime',
      );
    }
  });

  test('Android builds at least the API level the keystore needs', () {
    // The file is TOML, which the YAML parser cannot read; `minSdk` sits on its
    // own line under `[versions]`.
    final line = File('android/gradle/libs.versions.toml')
        .readAsLinesSync()
        .firstWhere((line) => line.trimLeft().startsWith('minSdk'));
    final minSdk = int.parse(line.split('=').last.trim().replaceAll('"', ''));

    expect(
      minSdk,
      greaterThanOrEqualTo(23),
      reason:
          'flutter_secure_storage uses AES-GCM with RSA key wrapping, '
          'which needs Android 6.0 (API 23)',
    );
  });

  test('no token is kept in a place that is not the keystore', () {
    // The keys the app writes to shared_preferences; a session key here would be
    // a session in plain text.
    final constant = File('lib/common/constant.dart').readAsStringSync();
    for (final line in constant.split('\n')) {
      if (!line.startsWith('const ') || !line.contains('Key =')) continue;
      final name = line.split(' ')[1].toLowerCase();
      expect(
        name,
        isNot(
          anyOf(contains('token'), contains('session'), contains('refresh')),
        ),
        reason: 'a credential key in shared_preferences: $line',
      );
    }
  });
}
