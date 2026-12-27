import 'dart:io';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/package.dart' as package;
import '../../tool/src/package/context.dart';
import '../../tool/src/package/manifest.dart';
import '../../tool/src/package/steps.dart';

/// What `tool/package.dart` writes into `env.json` and what it names the
/// artifacts: the two things `lox-release.yaml` drives from its dispatch inputs.
void main() {
  PackageContext context(
    ReleaseOs os, {
    ReleaseArch arch = ReleaseArch.amd64,
    String prefix = releaseFilePrefix,
  }) {
    return PackageContext(
      root: Directory.current.path,
      os: os,
      arch: arch,
      version: '0.9.7',
      channel: 'stable',
      commit: 'c' * 40,
      pubspecVersion: '0.9.7+2026122620',
      description: '',
      outputDirectory: 'dist',
      filePrefix: prefix,
    );
  }

  ManifestEntry entry(
    String name, {
    ReleaseOs os = ReleaseOs.linux,
    String version = '0.9.7',
  }) {
    return ManifestEntry(
      name: name,
      sha256: '0' * 64,
      size: 1,
      version: version,
      channel: 'stable',
      os: os,
      arch: ReleaseArch.amd64,
      form: null,
      commit: 'c' * 40,
    );
  }

  group('the LoxCloud base URLs of a build', () {
    ArgResults parse(List<String> arguments) =>
        package.createPackageArgParser().parse(arguments);

    test('are left out of env.json when nothing supplies them', () {
      // An empty string in env.json would override the app's own compiled
      // default with nothing, so an absent value has to stay absent.
      expect(
        package.buildDefines(env: 'pre'),
        isNot(contains('LOX_API_BASE_URL')),
      );
      expect(
        package.buildDefines(env: 'pre'),
        isNot(contains('LOX_WEB_BASE_URL')),
      );
      final urls = package.resolveLoxBaseUrls(parse([]));
      expect(urls.api, isNull);
      expect(urls.web, isNull);
    });

    test('are written to env.json from the command line', () {
      expect(
        package.buildDefines(
          env: 'stable',
          apiBaseUrl: 'https://api.example.com',
          webBaseUrl: 'https://panel.example.com',
        ),
        {
          'APP_ENV': 'stable',
          'LOX_API_BASE_URL': 'https://api.example.com',
          'LOX_WEB_BASE_URL': 'https://panel.example.com',
        },
      );
    });

    test('come from the options', () {
      final urls = package.resolveLoxBaseUrls(
        parse([
          '--api-base-url',
          'https://api.example.com',
          '--web-base-url',
          'https://panel.example.com',
        ]),
      );

      expect(urls.api, 'https://api.example.com');
      expect(urls.web, 'https://panel.example.com');
    });

    test('are normalised the way the app normalises them', () {
      // A trailing slash and a path are both dropped: every endpoint is
      // appended to `/api/rpc` and the panel links to its own paths.
      final urls = package.resolveLoxBaseUrls(
        parse([
          '--api-base-url',
          'https://api.example.com/',
          '--web-base-url',
          'https://panel.example.com/some/path',
        ]),
      );

      expect(urls.api, 'https://api.example.com');
      expect(urls.web, 'https://panel.example.com');
    });

    test('refuse a value that is not an http(s) base URL', () {
      for (final value in [
        'not a url',
        'ftp://api.example.com',
        'https://user:secret@api.example.com',
        'https://',
      ]) {
        expect(
          () => package.resolveLoxBaseUrls(parse(['--api-base-url', value])),
          throwsA(isA<PackageError>()),
          reason: value,
        );
      }
    });

    test('never echo the credentials of a refused URL', () {
      try {
        package.resolveLoxBaseUrls(
          parse(['--api-base-url', 'https://user:hunter2@api.example.com']),
        );
        fail('a URL with credentials is not a base URL');
      } on PackageError catch (error) {
        expect(error.message, isNot(contains('hunter2')));
      }
    });
  });

  group('the artifact prefix', () {
    test('defaults to the one every reader looks the files up by', () {
      expect(
        context(ReleaseOs.linux).assetName(ReleaseArch.amd64, 'deb'),
        'FlClash-0.9.7-linux-amd64.deb',
      );
      expect(
        context(ReleaseOs.linux).checksumsName,
        'FlClash-0.9.7-SHA256SUMS',
      );
    });

    test(
      'names every artifact and the checksum file with the given prefix',
      () {
        final linux = context(ReleaseOs.linux, prefix: 'LoxCloud');

        expect(
          linux.assetName(ReleaseArch.amd64, 'deb'),
          'LoxCloud-0.9.7-linux-amd64.deb',
        );
        expect(linux.checksumsName, 'LoxCloud-0.9.7-SHA256SUMS');
        expect(
          context(
            ReleaseOs.windows,
            prefix: 'LoxCloud',
          ).assetName(ReleaseArch.amd64, 'exe', form: ReleaseForm.setup),
          'LoxCloud-0.9.7-windows-amd64-setup.exe',
        );
      },
    );

    test('refuses a prefix that cannot start a file name', () {
      for (final prefix in ['', '.hidden', 'a/b', 'a b', 'Lox+Cloud']) {
        expect(
          () => context(
            ReleaseOs.linux,
            prefix: prefix,
          ).assetName(ReleaseArch.amd64, 'deb'),
          throwsArgumentError,
          reason: prefix,
        );
      }
      for (final prefix in ['LoxCloud', 'lox-cloud_2', 'A1']) {
        expect(
          context(
            ReleaseOs.linux,
            prefix: prefix,
          ).assetName(ReleaseArch.amd64, 'deb'),
          startsWith('$prefix-'),
        );
      }
    });

    test('is recorded in the manifest so a merge can carry it on', () {
      final temp = Directory.systemTemp.createTempSync('package_prefix');
      addTearDown(() => temp.deleteSync(recursive: true));

      final checksums = writeManifest(temp.path, [
        entry('LoxCloud-0.9.7-linux-amd64.deb'),
      ], prefix: 'LoxCloud');

      expect(checksums, 'LoxCloud-0.9.7-SHA256SUMS');
      expect(manifestPrefix(temp.path), 'LoxCloud');
    });

    test(
      'reads back as the upstream prefix in a manifest that predates it',
      () {
        final temp = Directory.systemTemp.createTempSync('package_prefix_old');
        addTearDown(() => temp.deleteSync(recursive: true));
        writeManifest(temp.path, [entry('FlClash-0.9.7-linux-amd64.deb')]);

        // A manifest written before the prefix was recorded names its files the
        // way every earlier release did.
        final json = File(p.join(temp.path, manifestName));
        json.writeAsStringSync(
          json.readAsStringSync().replaceFirst('"prefix": "FlClash",\n', ''),
        );

        expect(json.readAsStringSync(), isNot(contains('"prefix"')));
        expect(manifestPrefix(temp.path), releaseFilePrefix);
      },
    );

    test('refuses to merge manifests that name their files differently', () {
      final temp = Directory.systemTemp.createTempSync('package_prefix_merge');
      addTearDown(() => temp.deleteSync(recursive: true));
      for (final (directory, prefix, name, os) in [
        ('a', 'FlClash', 'FlClash-0.9.7-linux-amd64.deb', ReleaseOs.linux),
        ('b', 'LoxCloud', 'LoxCloud-0.9.7-macos-amd64.dmg', ReleaseOs.macos),
      ]) {
        final dir = p.join(temp.path, directory);
        Directory(dir).createSync(recursive: true);
        final file = File(p.join(dir, name))..writeAsStringSync(name);
        writeManifest(dir, [
          ManifestEntry(
            name: name,
            sha256: sha256.convert(file.readAsBytesSync()).toString(),
            size: file.lengthSync(),
            version: '0.9.7',
            channel: 'stable',
            os: os,
            arch: ReleaseArch.amd64,
            form: null,
            commit: 'c' * 40,
          ),
        ], prefix: prefix);
      }

      expect(
        () => mergeManifests([
          p.join(temp.path, 'a'),
          p.join(temp.path, 'b'),
        ], p.join(temp.path, 'dist')),
        throwsA(
          isA<PackageError>().having(
            (error) => error.message,
            'message',
            contains('name their files with'),
          ),
        ),
      );
    });
  });
}
