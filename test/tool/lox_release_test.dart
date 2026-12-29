import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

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

  String? action(YamlMap step) => (step['uses'] as String?)?.split('@').first;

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
      final plan = run(job('plan'), 'Resolve the inputs');

      for (final platform in ['android', 'macos', 'windows', 'linux']) {
        expect(
          plan,
          contains('"platform":"$platform"'),
          reason: '$platform is one of the four this fork ships',
        );
      }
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

    test('runs every step that reads a bash variable under bash', () {
      for (final step in steps(job('build'))) {
        final script = step['run'] as String? ?? '';
        final condition = step['if'].toString();
        final onWindows =
            !condition.contains('matrix.platform ==') ||
            condition.contains("'windows'");
        if (onWindows && script.contains(r'$')) {
          expect(step['shell'], 'bash', reason: step['name'] as String);
        }
      }
    });

    test('packages with dart, which builds no hook for the runner', () {
      expect(
        run(job('build'), 'Package'),
        contains('\ndart tool/package.dart'),
      );
    });

    test('writes notes from this release, prereleases from untagged work', () {
      final notes = run(job('publish'), 'Write the release notes');

      expect(notes, isNot(contains('release_template')));
      expect(notes, contains(r'"$TAG" != *-*'));
      expect(notes, contains('build --unreleased'));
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

    ProcessResult sign(Directory temp, Map<String, String> secrets) {
      Directory(p.join(temp.path, 'android/app')).createSync(recursive: true);
      return Process.runSync(
        'bash',
        ['-c', run(job('build'), 'Set up Android signing')],
        workingDirectory: temp.path,
        environment: secrets,
      );
    }

    const secrets = {
      'KEYSTORE_BASE64': 'a2V5',
      'SIGNING_KEY_ALIAS': 'alias',
      'SIGNING_STORE_PASSWORD': 'store',
      'SIGNING_KEY_PASSWORD': 'key',
    };

    test('fails the build when any Android signing secret is missing', () {
      for (final name in secrets.keys) {
        final temp = Directory.systemTemp.createTempSync('lox_signing');
        addTearDown(() => temp.deleteSync(recursive: true));

        final result = sign(temp, {...secrets, name: ''});

        expect(result.exitCode, isNot(0), reason: name);
        expect(result.stdout, contains('::error::no ANDROID_'));
        expect(
          File(p.join(temp.path, 'android/app/keystore.jks')).existsSync(),
          isFalse,
        );
      }
    });

    test('writes the release key when all four secrets are set', () {
      final temp = Directory.systemTemp.createTempSync('lox_signing');
      addTearDown(() => temp.deleteSync(recursive: true));

      expect(sign(temp, secrets).exitCode, 0);
      expect(
        File(p.join(temp.path, 'android/app/keystore.jks')).readAsStringSync(),
        'key',
      );
      expect(
        File(p.join(temp.path, 'android/local.properties')).readAsLinesSync(),
        ['keyAlias=alias', 'storePassword=store', 'keyPassword=key'],
      );
    });

    test('signs with the debug key only in a run started for it', () {
      final input =
          ((workflow()['on'] as YamlMap)['workflow_dispatch']
                  as YamlMap)['inputs']['debug_signing']
              as YamlMap;
      final build = job('build');

      expect(input['default'], isFalse);
      for (final guarded in [
        step(build, 'Set up Android signing')['if'],
        build['environment'],
      ]) {
        expect(guarded, contains('!inputs.debug_signing'));
      }
      expect(
        (step(build, 'Package')['env'] as YamlMap)['DEBUG_SIGNING'],
        contains('inputs.debug_signing'),
      );
      expect(
        run(build, 'Package'),
        contains(r'if [[ "$DEBUG_SIGNING" == true ]]; then'),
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
      for (final name in ['storepassword=', 'keypassword=']) {
        for (final match in RegExp(name).allMatches(text)) {
          expect(
            text.substring(match.end).split('\n').first,
            startsWith('%s'),
            reason: '$name is written from a secret, never from a literal',
          );
        }
      }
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
      ).singleWhere((step) => action(step) == 'softprops/action-gh-release');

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
      ).singleWhere((step) => action(step) == 'softprops/action-gh-release');

      expect(release['if'].toString(), contains('ref_type'));
      expect(release['if'].toString(), contains('tag'));
      expect(release['if'].toString(), contains("event_name == 'push'"));
    });

    test('gathers the artifacts and their checksums into one release', () {
      final publish = job('publish');
      final names = [for (final step in steps(publish)) step['name']];

      expect(names, contains('Merge the build manifests'));
      expect(
        run(publish, 'Merge the build manifests'),
        contains('tool/package.dart merge'),
      );

      final upload = steps(
        job('build'),
      ).singleWhere((step) => action(step) == 'actions/upload-artifact');
      expect((upload['with'] as YamlMap)['path'], './dist');
      expect(
        (step(publish, 'Download the artifacts')['with'] as YamlMap)['pattern'],
        'artifact-*',
      );
    });

    test('the draft release carries the whole dist directory', () {
      final release = steps(
        job('publish'),
      ).singleWhere((step) => action(step) == 'softprops/action-gh-release');

      expect((release['with'] as YamlMap)['files'], './dist/*');
    });

    test('every job that packages gets the pinned Flutter', () {
      expect((workflow()['env'] as YamlMap)['FLUTTER_VERSION'], '3.50.3');
      for (final name in ['build', 'publish']) {
        final flutter = steps(
          job(name),
        ).singleWhere((step) => action(step) == 'subosito/flutter-action');
        expect(
          (flutter['with'] as YamlMap)['flutter-version'].toString(),
          contains('FLUTTER_VERSION'),
        );
      }
    });
  });

  group('the plan job decides', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('lox_release_plan'));
    tearDown(() => temp.deleteSync(recursive: true));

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
      final tagged = plan(ref: 'refs/tags/v0.9.8', refName: 'v0.9.8');
      expect(tagged['version'], startsWith('0.9.8+'));
      expect(
        int.parse(tagged['version']!.split('+').last),
        greaterThan(2026110401),
      );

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
