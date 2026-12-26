import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// `lox-release.yaml` is the pipeline that packages this fork's four platforms
/// and opens a draft release. It sits beside upstream's `build.yaml` rather than
/// inside it: that file's release jobs are gated on
/// `github.repository == 'concord-net/FlClash'` and five tests under test/tool/
/// assert its shape, so the fork's own packaging lives in a file of its own and
/// the contracts of both are pinned here and there.
void main() {
  YamlMap read(String path) =>
      loadYaml(File(path).readAsStringSync()) as YamlMap;

  YamlMap workflow() => read('.github/workflows/lox-release.yaml');

  YamlMap job(String name) => (workflow()['jobs'] as YamlMap)[name] as YamlMap;

  List<YamlMap> steps(YamlMap job) => [
    for (final step in job['steps'] as YamlList) step as YamlMap,
  ];

  YamlMap step(YamlMap job, String name) =>
      steps(job).singleWhere((step) => step['name'] == name);

  String run(YamlMap job, String name) => step(job, name)['run'] as String;

  /// Every string a step holds, so a check can look for a value wherever YAML
  /// puts it: a `run` block, an `env` value or a `with` value.
  String stepText(YamlMap step) {
    final text = StringBuffer();
    void walk(Object? node) {
      switch (node) {
        case String():
          text.writeln(node);
        case YamlMap():
          for (final value in node.values) {
            walk(value);
          }
        case YamlList():
          for (final value in node) {
            walk(value);
          }
      }
    }

    walk(step);
    return text.toString();
  }

  group('lox-release.yaml', () {
    test('is a workflow a tag or a hand start runs', () {
      final triggers = workflow()['on'] as YamlMap;

      expect(triggers.keys, containsAll(['push', 'workflow_dispatch']));
      expect(
        (triggers['push'] as YamlMap)['tags'],
        contains('v*'),
        reason: 'a v* tag is what publishes a release',
      );
    });

    test('packages all four platforms this fork ships', () {
      // The matrix is resolved by the plan job, which filters a fixed row list
      // by the platforms the run asked for; `matrix` cannot be read from a
      // job-level `if`, so this is where the four platforms are named.
      final plan = run(job('plan'), 'Resolve the inputs');

      for (final platform in ['android', 'macos', 'windows', 'linux']) {
        expect(
          plan,
          contains('"platform":"$platform"'),
          reason: '$platform is one of the four this fork ships',
        );
      }
      // macOS ships two disk images, one per architecture.
      expect(plan, contains('"arch":"arm64"'));
      expect(plan, contains('"arch":"amd64"'));
      expect(
        (job('build')['strategy'] as YamlMap)['matrix']['include'].toString(),
        contains('fromJSON(needs.plan.outputs.matrix)'),
        reason: 'the plan decides which rows run',
      );
    });

    test('fetches the submodules over HTTPS', () {
      final checkout = step(job('build'), 'Checkout');
      final withBlock = checkout['with'] as YamlMap;

      expect(withBlock['submodules'].toString(), 'recursive');

      // .gitmodules is git-config syntax, indented with tabs, which a YAML
      // parser rejects; the URLs are read as the lines they are.
      final urls = [
        for (final line in File('.gitmodules').readAsStringSync().split('\n'))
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

    test('hands the build both LoxCloud base URLs', () {
      final package = step(job('build'), 'Package');
      final environment = package['env'] as YamlMap;

      expect(
        environment['LOX_API_BASE_URL'].toString(),
        contains('api_base_url'),
      );
      expect(
        environment['LOX_WEB_BASE_URL'].toString(),
        contains('web_base_url'),
      );
      expect(run(job('build'), 'Package'), contains('tool/package.dart'));
    });

    test('signs Android only when all four secrets are set', () {
      final signing = run(job('build'), 'Set up Android signing');

      for (final secret in [
        'ANDROID_KEYSTORE_BASE64',
        'ANDROID_KEY_ALIAS',
        'ANDROID_STORE_PASSWORD',
        'ANDROID_KEY_PASSWORD',
      ]) {
        expect(
          stepText(step(job('build'), 'Set up Android signing')),
          contains(secret),
          reason: '$secret is one of the four a release signs with',
        );
      }
      // An empty keystore file makes Gradle fail, where a missing one falls back
      // to the debug key; the gate has to run before the decode.
      expect(signing, contains(r'if [[ -z "$KEYSTORE_BASE64"'));
      expect(
        signing.indexOf(r'if [[ -z'),
        lessThan(signing.indexOf('base64 --decode')),
        reason: 'the four secrets are checked before anything is written',
      );
    });

    test('never carries a secret, a password or a certificate of its own', () {
      final text = File(
        '.github/workflows/lox-release.yaml',
      ).readAsStringSync().toLowerCase();

      for (final needle in [
        'begin rsa private key',
        'begin openssh private key',
        'begin certificate',
      ]) {
        expect(text, isNot(contains(needle)));
      }
      // The two passwords are only ever written from the secret context: a
      // literal would look like `storePassword=hunter2`, where the file's own
      // printf writes the value through a `%s` placeholder.
      for (final name in ['storepassword=', 'keypassword=']) {
        for (final match in RegExp(name).allMatches(text)) {
          expect(
            text.substring(match.end).split('\n').first,
            startsWith('%s'),
            reason: '$name is written from a secret, never from a literal',
          );
        }
      }
      // Every credential the file touches arrives as a secret context.
      expect(
        RegExp(
          r'\$\{\{ *secrets\.[a-z0-9_]+ *\}\}',
        ).allMatches(text).map((match) => match[0]).toSet(),
        {
          r'${{ secrets.android_keystore_base64 }}',
          r'${{ secrets.android_key_alias }}',
          r'${{ secrets.android_store_password }}',
          r'${{ secrets.android_key_password }}',
        },
      );
    });

    test('publishes a draft release and nothing to Homebrew, F-Droid or '
        'Telegram', () {
      // Comments name the upstream push steps this file deliberately lacks, so
      // only the code below them is searched.
      final text = [
        for (final line in File(
          '.github/workflows/lox-release.yaml',
        ).readAsLinesSync())
          if (!line.trimLeft().startsWith('#')) line,
      ].join('\n').toLowerCase();
      final release = steps(
        job('publish'),
      ).singleWhere((step) => step['uses'] == 'softprops/action-gh-release@v2');

      expect((release['with'] as YamlMap)['draft'].toString(), 'true');
      for (final upstream in [
        'homebrew',
        'fdroid',
        'cpina/github-action-push-to-another-repository',
        'telegram',
        'publish.dart',
      ]) {
        expect(
          text,
          isNot(contains(upstream)),
          reason: 'a draft is published by hand, never pushed anywhere',
        );
      }
    });

    test('opens a draft release for a tag alone', () {
      final release = steps(
        job('publish'),
      ).singleWhere((step) => step['uses'] == 'softprops/action-gh-release@v2');

      // A hand-started run leaves its packages as workflow artifacts; only a
      // tag gets a release page, and that page stays a draft.
      expect(release['if'].toString(), contains('ref_type'));
      expect(release['if'].toString(), contains('tag'));
    });

    test('gathers the artifacts and their checksums into one release', () {
      final publish = job('publish');
      final names = [for (final step in steps(publish)) step['name']];

      expect(names, contains('Merge the build manifests'));
      expect(
        run(publish, 'Merge the build manifests'),
        contains('tool/package.dart merge'),
      );

      // Each platform job uploads what it packaged, and the publish job reads
      // every one of them back.
      final upload = steps(
        job('build'),
      ).singleWhere((step) => step['uses'] == 'actions/upload-artifact@v4');
      expect((upload['with'] as YamlMap)['path'], './dist');
      expect(
        (step(publish, 'Download the artifacts')['with'] as YamlMap)['pattern'],
        'artifact-*',
      );
    });

    test('the draft release carries the whole dist directory', () {
      final release = steps(
        job('publish'),
      ).singleWhere((step) => step['uses'] == 'softprops/action-gh-release@v2');

      expect((release['with'] as YamlMap)['files'], './dist/*');
    });

    test('every job that packages gets the pinned Flutter', () {
      // build.yaml pins FLUTTER_VERSION and flutter_pin_test.dart asserts it
      // against a release the app can run on; the fork's pipeline builds with
      // the same SDK, not with whatever `stable` means today.
      expect((workflow()['env'] as YamlMap)['FLUTTER_VERSION'], '3.50.3');
      for (final name in ['build', 'publish']) {
        final flutter = steps(
          job(name),
        ).singleWhere((step) => step['uses'] == 'subosito/flutter-action@v2');
        expect(
          (flutter['with'] as YamlMap)['flutter-version'].toString(),
          contains('FLUTTER_VERSION'),
        );
      }
    });
  });

  /// The plan job's shell, run against a temporary checkout so its decisions
  /// are checked as the bash they are rather than as the YAML they sit in.
  group('the plan job decides', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('lox_release_plan'));
    tearDown(() => temp.deleteSync(recursive: true));

    /// Runs the plan script and returns its `$GITHUB_OUTPUT` as a map.
    Map<String, String> plan({
      String ref = 'refs/heads/main',
      String refName = 'main',
      Map<String, String> inputs = const {},
      Map<String, String> variables = const {},
    }) {
      File(
        p.join(temp.path, 'pubspec.yaml'),
      ).writeAsStringSync('name: fl_clash\nversion: 0.9.7+2026110401\n');
      final script = File(p.join(temp.path, 'plan.sh'))
        ..writeAsStringSync(run(job('plan'), 'Resolve the inputs'));
      final output = File(p.join(temp.path, 'output'));
      final result = Process.runSync(
        'bash',
        [script.path],
        workingDirectory: temp.path,
        environment: {
          'GITHUB_REF': ref,
          'GITHUB_REF_NAME': refName,
          'GITHUB_OUTPUT': output.path,
          'PATH': Platform.environment['PATH']!,
          ...inputs,
          ...variables,
        },
      );
      if (result.exitCode != 0) {
        fail('the plan job exited with ${result.exitCode}: ${result.stderr}');
      }
      return {
        for (final line in output.readAsLinesSync())
          if (line.contains('='))
            line.substring(0, line.indexOf('=')): line.substring(
              line.indexOf('=') + 1,
            ),
      };
    }

    test('every platform when a tag asks for none', () {
      final outputs = plan(ref: 'refs/tags/v0.9.8', refName: 'v0.9.8');
      final matrix = jsonDecode(outputs['matrix']!) as List;

      expect(matrix.map((row) => (row as Map)['platform']).toSet(), {
        'android',
        'macos',
        'windows',
        'linux',
      });
      // Five rows: macOS ships one disk image per architecture.
      expect(matrix, hasLength(5));
    });

    test('only the platforms a hand start asks for', () {
      final outputs = plan(inputs: {'INPUT_PLATFORMS': 'android,macos'});
      final matrix = jsonDecode(outputs['matrix']!) as List;

      expect(matrix.map((row) => (row as Map)['platform']), [
        'android',
        'macos',
        'macos',
      ]);
    });

    test('a channel from the tag, and a prerelease for a hand start', () {
      expect(plan(ref: 'refs/tags/v0.9.8', refName: 'v0.9.8')['env'], 'stable');
      expect(
        plan(ref: 'refs/tags/v0.9.8-pre.2', refName: 'v0.9.8-pre.2')['env'],
        'pre',
      );
      expect(plan()['env'], 'pre');
      expect(plan(inputs: {'INPUT_ENV': 'dev'})['env'], 'dev');
    });

    test('a version from a tag, and none for a hand start', () {
      // A tag fixes the version and the clock keeps the build number rising
      // past pubspec's, which Android refuses to go below.
      final tagged = plan(ref: 'refs/tags/v0.9.8', refName: 'v0.9.8');
      expect(tagged['version'], startsWith('0.9.8+'));
      expect(
        int.parse(tagged['version']!.split('+').last),
        greaterThan(2026110401),
      );

      // A hand start is named a nightly by tool/package.dart itself.
      expect(plan()['version'], isEmpty);
    });

    test('a base URL from the inputs first and the variables second', () {
      final variables = plan(
        variables: {
          'VAR_API_BASE_URL': 'https://api.staging.example.com',
          'VAR_WEB_BASE_URL': 'https://panel.staging.example.com',
        },
      );
      expect(variables['api_base_url'], 'https://api.staging.example.com');
      expect(variables['web_base_url'], 'https://panel.staging.example.com');

      final inputs = plan(
        inputs: {
          'INPUT_API_BASE_URL': 'https://api.example.com',
          'INPUT_WEB_BASE_URL': 'https://panel.example.com',
        },
        variables: {'VAR_API_BASE_URL': 'https://api.staging.example.com'},
      );
      expect(inputs['api_base_url'], 'https://api.example.com');
      expect(inputs['web_base_url'], 'https://panel.example.com');

      // Nobody set one: it stays empty, and env.json leaves it out.
      final neither = plan();
      expect(neither['api_base_url'], isEmpty);
      expect(neither['web_base_url'], isEmpty);
    });

    test('refuses a tag that is no release', () {
      expect(
        () => plan(ref: 'refs/tags/v0.9.8-rs.1', refName: 'v0.9.8-rs.1'),
        throwsA(anything),
      );
    });

    test('refuses a platform this fork does not ship', () {
      expect(() => plan(inputs: {'INPUT_PLATFORMS': 'ios'}), throwsA(anything));
    });
  });

  group('upstream workflows this fork does not run', () {
    test('the issue gate has no automatic trigger left', () {
      final triggers = read('.github/workflows/issue-gate.yaml')['on'];

      // `!github.event.repository.fork` is true on a standalone repository, so
      // `issues` and the nightly `schedule` would have run upstream's
      // close-and-lock sweep against this repository's own issues.
      expect(triggers, isA<YamlMap>());
      expect((triggers as YamlMap).keys, ['workflow_dispatch']);
    });

    test('the issue gate jobs still check the repository they were written '
        'for', () {
      final jobs = read('.github/workflows/issue-gate.yaml')['jobs'] as YamlMap;

      for (final name in ['check', 'sweep']) {
        expect(
          (jobs[name] as YamlMap)['if'].toString(),
          contains("github.repository == 'concord-net/FlClash'"),
          reason: '$name must not act on this repository',
        );
      }
    });

    test('the Pages deployment has no automatic trigger left', () {
      final triggers = read('.github/workflows/pages.yaml')['on'];

      // It ran on pushes that touch site/** and after every `build` run, and
      // every one of those runs was skipped by its own repository check.
      expect(triggers, isA<YamlMap>());
      expect((triggers as YamlMap).keys, ['workflow_dispatch']);
    });

    test('the Pages jobs still check the repository they were written for', () {
      final jobs = read('.github/workflows/pages.yaml')['jobs'] as YamlMap;

      for (final name in ['tag', 'deploy']) {
        expect(
          (jobs[name] as YamlMap)['if'].toString(),
          contains("github.repository == 'concord-net/FlClash'"),
          reason: '$name must not deploy from this repository',
        );
      }
    });
  });

  group('build.yaml keeps the upstream contract', () {
    test('its PR gate and release jobs are untouched', () {
      final jobs = read('.github/workflows/build.yaml')['jobs'] as YamlMap;

      // The fork adds lox-release.yaml beside this file rather than editing it,
      // so these jobs stay exactly what upstream's tests pin.
      expect(jobs.keys, containsAll(['pr-gate', 'version', 'build', 'upload']));
      expect(
        (jobs['pr-gate'] as YamlMap)['if'].toString(),
        contains('pull_request'),
      );
      expect(
        (jobs['build'] as YamlMap)['if'].toString(),
        contains("github.repository == 'concord-net/FlClash'"),
      );
    });
  });
}
