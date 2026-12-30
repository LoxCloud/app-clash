import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'steps.dart';
import 'version.dart';

const upstreamVersion = 'v0.9.7';
const upstreamImportSubject =
    'feat: import FlClash v0.9.7 as the LoxCloud client';

String sourceArchiveName(String version) =>
    '$releaseFilePrefix-$version-source.tar.gz';

/// Files that may hold a signing key or a credential. The certificates and
/// keys the vendored crates test with are published upstream.
List<String> forbiddenSourceFiles(Iterable<String> paths) {
  final pattern = RegExp(
    r'(^|/)(\.env(\..+)?|env\.json|(local|key|signing)\.properties|'
    r'google-services\.json|[^/]+\.(jks|keystore|p12|pfx|mobileprovision))$',
  );
  return [
    for (final path in paths)
      if (!path.startsWith('concord/vendor/') && pattern.hasMatch(path)) path,
  ];
}

String modificationNotice({
  required String version,
  required String commit,
  required Map<String, String> submodules,
  required List<String> changes,
}) =>
    '''
# LoxCloud $version source

The complete source of LoxCloud $version, built from commit `$commit`. It is a
modified version of FlClash $upstreamVersion (https://github.com/concord-net/FlClash),
distributed under the GNU General Public License v3.0; see `LICENSE` and
`THIRD_PARTY_NOTICES.md`. The changes made to FlClash, with their dates, are
listed at the end.

| Submodule | Commit |
| --- | --- |
${[for (final MapEntry(:key, :value) in submodules.entries) '| `$key` | `$value` |'].join('\n')}

## Build

Install the toolchain `README.md` lists, in those versions, then run in this directory:

```bash
bash tool/fetch_ca_bundle.sh
flutter pub get
dart tool/package.dart android --arch arm64 --allow-debug-signing
dart tool/package.dart            # the desktop package of this computer
```

Packages land in `dist/`. The Android one is a test build signed with your own
debug key; to sign with a release key, see `.agents/commands.md`.

## Changes to FlClash $upstreamVersion

${changes.map((change) => '- $change').join('\n')}
''';

/// Writes the source of `HEAD` with both submodules at their pinned commits.
/// Only tracked files go in, so a local change or key never does.
Future<File> writeSourceArchive(String root, String output) async {
  final resolved = await resolveVersion(root);
  final name = sourceArchiveName(resolved.version);
  final top = p.basenameWithoutExtension(p.basenameWithoutExtension(name));
  Directory(output).createSync(recursive: true);
  final staging = Directory.systemTemp.createTempSync('flclash_source');
  try {
    final tree = Directory(p.join(staging.path, top))..createSync();
    await _export(root, 'HEAD', tree.path);
    final submodules = await _submodules(root);
    for (final MapEntry(:key, :value) in submodules.entries) {
      await _export(p.join(root, key), value, p.join(tree.path, key));
    }
    final paths = [
      for (final entry in tree.listSync(recursive: true, followLinks: false))
        if (entry is! Directory)
          p.split(p.relative(entry.path, from: tree.path)).join('/'),
    ];
    final forbidden = forbiddenSourceFiles(paths);
    if (forbidden.isNotEmpty) {
      throw PackageError('the source holds ${forbidden.join(', ')}');
    }
    _writeVersion(tree.path, pubspecVersionOf(root));
    File(p.join(tree.path, sourceVersionFile)).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'version': resolved.version, 'commit': resolved.commit, 'tag': resolved.tag, 'submodules': submodules})}\n',
    );
    File(p.join(tree.path, 'SOURCE.md')).writeAsStringSync(
      modificationNotice(
        version: resolved.version,
        commit: resolved.commit,
        submodules: submodules,
        changes: await _changes(root),
      ),
    );
    final archive = File(p.absolute(output, name));
    await capture('tar', ['-czf', archive.path, '-C', staging.path, top]);
    return archive;
  } finally {
    staging.deleteSync(recursive: true);
  }
}

/// Adds [file] to the checksum file a merged release already has.
Future<void> addChecksum(String directory, File file) async {
  final line =
      '${await sha256.bind(file.openRead()).first}  ${p.basename(file.path)}';
  final sums = [
    for (final entry in Directory(directory).listSync().whereType<File>())
      if (entry.path.endsWith('-SHA256SUMS')) entry,
  ];
  if (sums.length != 1) {
    throw PackageError('$directory holds ${sums.length} checksum files, not 1');
  }
  final kept = [
    for (final entry in sums.single.readAsLinesSync())
      if (!entry.endsWith('  ${p.basename(file.path)}')) entry,
  ];
  sums.single.writeAsStringSync('${[...kept, line].join('\n')}\n');
}

Future<void> _export(String repository, String commit, String target) async {
  final archive = '$target.tar';
  Directory(target).createSync(recursive: true);
  await capture('git', [
    'archive',
    '--format=tar',
    '--output=$archive',
    commit,
  ], workingDirectory: repository);
  await capture('tar', ['-xf', archive, '-C', target]);
  File(archive).deleteSync();
}

Future<Map<String, String>> _submodules(String root) async {
  final listing = await capture('git', [
    'ls-tree',
    '-r',
    'HEAD',
  ], workingDirectory: root);
  return {
    for (final line in listing.split('\n'))
      if (line.startsWith('160000 commit '))
        line.split('\t').last: line.split('\t').first.split(' ').last,
  };
}

Future<List<String>> _changes(String root) async {
  final log = await capture('git', [
    'log',
    '--no-merges',
    '--date=short',
    '--format=%H%x09%ad: %s',
  ], workingDirectory: root);
  final lines = log.split('\n');
  final base = lines.indexWhere((line) => line.endsWith(upstreamImportSubject));
  if (base < 0) {
    throw const PackageError(
      'the history does not reach the FlClash import; fetch all of it',
    );
  }
  return [for (final line in lines.take(base + 1)) line.split('\t').last];
}

void _writeVersion(String root, String version) {
  final pubspec = File(p.join(root, 'pubspec.yaml'));
  pubspec.writeAsStringSync(
    pubspec.readAsStringSync().replaceFirst(
      RegExp(r'^version: .*$', multiLine: true),
      'version: $version',
    ),
  );
}
