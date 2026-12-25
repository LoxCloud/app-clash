import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// LoxCloud/app-clash is a private repository, and upstream's `dart` job skips
/// private repositories unless it is started by hand. The `pr-gate` job is what
/// actually runs on a pull request, so its contract is pinned here.
void main() {
  YamlMap workflow() =>
      loadYaml(File('.github/workflows/build.yaml').readAsStringSync())
          as YamlMap;

  YamlMap job(String name) => (workflow()['jobs'] as YamlMap)[name] as YamlMap;

  List<String> stepNames(YamlMap job) => [
    for (final step in job['steps'] as YamlList)
      (step as YamlMap)['name'] as String,
  ];

  String stepRun(YamlMap job, String name) => [
    for (final step in job['steps'] as YamlList)
      if ((step as YamlMap)['name'] == name) step['run'] as String,
  ].single;

  test('a pull request to main starts the workflow', () {
    final triggers = workflow()['on'] as YamlMap;

    expect(triggers.keys, contains('pull_request'));
    expect((triggers['pull_request'] as YamlMap)['branches'], contains('main'));
  });

  test('the PR gate runs analyze and test on a private repository', () {
    final gate = job('pr-gate');
    final condition = gate['if'] as String;

    // Upstream's condition, which skips a private repository, must not gate it.
    expect(condition, contains('pull_request'));
    expect(condition, isNot(contains('repository.private')));
    expect(stepNames(gate), containsAll(['Analyze', 'Test']));
    expect(stepRun(gate, 'Analyze'), contains('flutter analyze'));
    expect(stepRun(gate, 'Test'), contains('flutter test'));
  });

  test('the PR gate fetches its submodules over HTTPS', () {
    final checkout = [
      for (final step in job('pr-gate')['steps'] as YamlList)
        if ((step as YamlMap)['name'] == 'Checkout') step,
    ].single;
    final withBlock = checkout['with'] as YamlMap;

    expect(withBlock['submodules'].toString(), 'true');

    // .gitmodules is git-config syntax, indented with tabs, which a YAML
    // parser rejects; the URLs are read as the lines they are.
    final gitmodules = File('.gitmodules').readAsStringSync();
    final urls = [
      for (final line in gitmodules.split('\n'))
        if (line.trim().startsWith('url = ')) line.trim().substring(6),
    ];
    expect(urls, hasLength(2), reason: 'both submodules are pinned');
    for (final url in urls) {
      expect(
        url,
        startsWith('https://'),
        reason: 'a private repository has no deploy key for SSH submodules',
      );
    }
  });

  test('the PR gate skips both native build hooks before testing', () {
    final skip = stepRun(job('pr-gate'), 'Skip the native build hooks');

    // `setup` builds the Concord Core for many minutes and `native` builds the
    // Rust plugin; the analyzer and the test suite need neither.
    expect(skip, contains('setup.build_assets = false'));
    expect(skip, contains('native.build_assets = false'));
  });
}
