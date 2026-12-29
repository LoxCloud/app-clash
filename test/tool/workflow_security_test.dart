import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

void main() {
  final workflows = [
    for (final file in Directory('.github/workflows').listSync())
      if (file is File) file,
  ];

  for (final file in workflows) {
    final name = p.basename(file.path);
    final yaml = loadYaml(file.readAsStringSync()) as YamlMap;

    test('$name pins every action to a full commit', () {
      final unpinned = [
        for (final line in file.readAsLinesSync())
          if (line.contains('uses: ') &&
              !RegExp(r'uses: [^@\s]+@[0-9a-f]{40} # v\d').hasMatch(line))
            line.trim(),
      ];

      expect(unpinned, isEmpty);
    });

    test('$name gives a pull request no write token and no secret', () {
      final triggers = yaml['on'] as YamlMap;

      expect(
        triggers.keys,
        isNot(anyElement(anyOf('pull_request_target', 'workflow_run'))),
      );
      expect((yaml['permissions'] as YamlMap)['contents'], 'read');
      if (!triggers.containsKey('pull_request')) return;
      final jobs = yaml['jobs'] as YamlMap;
      for (final MapEntry(:key, value: job as YamlMap) in jobs.entries) {
        final privileged =
            job.containsKey('permissions') || '$job'.contains('secrets.');
        final needs = [
          if (job['needs'] case final YamlList list) ...list else job['needs'],
        ].nonNulls;
        final conditions = [
          job['if'],
          for (final need in needs) (jobs[need] as YamlMap)['if'],
        ];
        expect(
          !privileged ||
              conditions.any(
                (condition) => '$condition'.contains(
                  "github.event_name == 'push' && "
                  "startsWith(github.ref, 'refs/tags/v')",
                ),
              ),
          isTrue,
          reason: '$key must only run for a pushed tag',
        );
      }
    });
  }

  test('git ignores every place a signing key is set up in', () {
    for (final path in [
      'android/signing.properties',
      'android/key.properties',
      'android/local.properties',
      'android/app/keystore.jks',
      'android/app/release.keystore',
    ]) {
      expect(
        Process.runSync('git', ['check-ignore', '-q', path]).exitCode,
        0,
        reason: path,
      );
    }
  });
}
