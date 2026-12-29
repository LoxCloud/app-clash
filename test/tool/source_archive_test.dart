import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/src/package/source_archive.dart';
import '../../tool/src/package/steps.dart';
import '../../tool/src/package/version.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('source_archive'));
  tearDown(() => temp.deleteSync(recursive: true));

  void git(String directory, List<String> arguments) {
    final result = Process.runSync('git', [
      '-c',
      'user.name=t',
      '-c',
      'user.email=t@example.com',
      '-c',
      'protocol.file.allow=always',
      ...arguments,
    ], workingDirectory: directory);
    if (result.exitCode != 0) fail('git $arguments: ${result.stderr}');
  }

  String repository(String name, Map<String, String> files, String subject) {
    final root = p.join(temp.path, name);
    for (final MapEntry(:key, :value) in files.entries) {
      File(p.join(root, key))
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
    }
    git(root, ['init', '-q']);
    git(root, ['add', '-A']);
    git(root, ['commit', '-q', '-m', subject]);
    return root;
  }

  String app({String import = upstreamImportSubject}) {
    final core = repository('core', {'core.rs': 'pinned'}, 'core');
    final root = repository('app', {
      'pubspec.yaml': 'name: x\nversion: 1.2.3+4\n',
    }, import);
    git(root, ['submodule', '-q', 'add', core, 'concord']);
    git(root, ['commit', '-q', '-m', 'feat: add the core']);
    return root;
  }

  test('packs the pinned submodule and builds without git', () async {
    final root = app();
    File(p.join(root, 'concord/core.rs')).writeAsStringSync('local edit');
    File(p.join(root, 'untracked.jks')).writeAsStringSync('key');
    File(
      p.join(root, 'pubspec.yaml'),
    ).writeAsStringSync('name: x\nversion: 1.2.4+9\nlocal: edit\n');

    final archive = await writeSourceArchive(root, p.join(temp.path, 'out'));
    final here = p.join(temp.path, 'unpacked');
    Directory(here).createSync();
    Process.runSync('tar', ['-xzf', archive.path, '-C', here]);
    final tree = Directory(here).listSync().single.path;
    String read(String path) => File(p.join(tree, path)).readAsStringSync();

    expect(p.basename(archive.path), '${p.basename(tree)}.tar.gz');
    expect(read('concord/core.rs'), 'pinned');
    expect(read('pubspec.yaml'), 'name: x\nversion: 1.2.4+9\n');
    expect(File(p.join(tree, 'untracked.jks')).existsSync(), isFalse);
    expect(read('SOURCE.md'), contains(': feat: add the core'));
    expect(await resolveVersion(tree), await resolveVersion(root));
  });

  test('needs the history back to the FlClash import', () async {
    await expectLater(
      writeSourceArchive(app(import: 'feat: x'), p.join(temp.path, 'out')),
      throwsA(isA<PackageError>()),
    );
  });

  test('refuses signing material and credentials', () {
    expect(
      forbiddenSourceFiles([
        'android/app/release.jks',
        'android/signing.properties',
        'env.json',
        '.env.production',
        'android/gradle.properties',
        'lib/env.dart',
        'concord/vendor/boring/test/cms.p12',
      ]),
      [
        'android/app/release.jks',
        'android/signing.properties',
        'env.json',
        '.env.production',
      ],
    );
  });

  test('lists the archive once in the checksum file', () async {
    final sums = File(p.join(temp.path, 'FlClash-1-SHA256SUMS'))
      ..writeAsStringSync('aa  FlClash-1.apk\n');
    final archive = File(p.join(temp.path, 'FlClash-1-source.tar.gz'))
      ..writeAsStringSync('x');

    await addChecksum(temp.path, archive);
    await addChecksum(temp.path, archive);

    expect(sums.readAsLinesSync(), [
      'aa  FlClash-1.apk',
      matches(r'^[0-9a-f]{64}  FlClash-1-source\.tar\.gz$'),
    ]);
  });

  test('the CA bundle script pins what CI builds with', () {
    final script = File('tool/fetch_ca_bundle.sh').readAsStringSync();
    final build = File('.github/workflows/build.yaml').readAsStringSync();
    String pinned(String name) =>
        RegExp('$name: (\\S+)').firstMatch(build)![1]!;

    expect(script, contains('name=${pinned('CA_BUNDLE')}\n'));
    expect(script, contains('sha256=${pinned('CA_BUNDLE_SHA256')}\n'));
  });
}
