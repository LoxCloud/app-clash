import 'dart:io';

import 'package:fl_clash/common/protocol.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

String _read(String path) => File(path).readAsStringSync();

/// Every scheme the Dart layer routes must be registered by each platform's own
/// configuration, and the upstream three must stay registered.
///
/// A scheme missing from one platform is invisible in a test run: the link
/// simply never arrives, so the app looks like it ignores it. This pins the
/// four files a registration lives in against `protocolSchemes`.
const _upstreamSchemes = ['clash', 'clashmeta', 'flclash'];

List<String> _androidSchemes(String manifest) {
  final schemes = <String>[];
  for (final match in RegExp(
    r'<data\s+android:scheme="([^"]+)"',
  ).allMatches(manifest)) {
    schemes.add(match.group(1)!);
  }
  return schemes;
}

/// The `android:host` values a filter declares, so the test can tell the
/// `install-config` filter from the one that must stand alone.
List<String> _androidHosts(String filter) {
  return [
    for (final match in RegExp(
      r'<data\s+android:host="([^"]+)"',
    ).allMatches(filter))
      match.group(1)!,
  ];
}

Iterable<String> _androidFilters(String manifest) {
  return RegExp(
    r'<intent-filter>.*?</intent-filter>',
    dotAll: true,
  ).allMatches(manifest).map((match) => match.group(0)!);
}

List<String> _linuxSchemes(String format) {
  final config =
      loadYaml(_read('linux/packaging/$format/make_config.yaml')) as YamlMap;
  return (config['supported_mime_type'] as YamlList).cast<String>();
}

void main() {
  group('the four platform registrations claim every routed scheme', () {
    test('Android declares them, lox in a filter of its own', () {
      final manifest = _read('android/app/src/main/AndroidManifest.xml');

      expect(_androidSchemes(manifest).toSet(), containsAll(protocolSchemes));

      final installConfig = _androidFilters(manifest).firstWhere(
        (filter) => _androidHosts(filter).contains('install-config'),
      );
      for (final scheme in _upstreamSchemes) {
        expect(
          installConfig,
          contains('android:scheme="$scheme"'),
          reason: '$scheme must keep reaching the install-config filter',
        );
      }

      final loxFilters = _androidFilters(
        manifest,
      ).where((filter) => filter.contains('android:scheme="lox"')).toList();
      expect(loxFilters, hasLength(1));
      expect(
        _androidHosts(loxFilters.single),
        isEmpty,
        reason:
            'a host on the lox filter would narrow it to that host and drop '
            'lox://import and lox://oauth/callback',
      );
      expect(loxFilters.single, contains('android.intent.action.VIEW'));
      expect(loxFilters.single, contains('android.intent.category.BROWSABLE'));
    });

    test('macOS lists them in CFBundleURLSchemes', () {
      final plist = _read('macos/Runner/Info.plist');
      final block = RegExp(
        r'<key>CFBundleURLSchemes</key>\s*<array>(.*?)</array>',
        dotAll: true,
      ).firstMatch(plist)!.group(1)!;
      final schemes = [
        for (final match in RegExp(
          r'<string>([^<]+)</string>',
        ).allMatches(block))
          match.group(1)!,
      ];

      expect(schemes.toSet(), containsAll(protocolSchemes));
    });

    test('Windows registers them in the installer', () {
      final iss = _read('windows/packaging/exe/inno_setup.iss');
      final block = RegExp(
        r'function ProtocolSchemes: TArrayOfString;\s*begin\s*(.*?)end;',
        dotAll: true,
      ).firstMatch(iss)!.group(1)!;
      final schemes = [
        for (final match in RegExp(r"'([^']+)'").allMatches(block))
          match.group(1)!,
      ];

      expect(schemes.toSet(), containsAll(protocolSchemes));
    });

    test('every Linux packaging format claims them as mime types', () {
      for (final format in ['deb', 'rpm', 'appimage']) {
        final types = _linuxSchemes(format);

        expect(
          types.toSet(),
          containsAll(protocolSchemes.map((s) => 'x-scheme-handler/$s')),
          reason: format,
        );
      }
    });
  });

  test('the Dart scheme list and the packaging agree in one place', () {
    // A scheme added to `protocolSchemes` but not to the four files above is
    // caught by the tests in the group; this states the pairing they rely on.
    for (final scheme in protocolSchemes) {
      expect(
        _linuxSchemes('deb'),
        contains('x-scheme-handler/$scheme'),
        reason: '$scheme is routed by Dart but not claimed by the deb',
      );
    }
  });
}
