import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The LoxCloud code must not put a credential in a log line.
///
/// This is a static check rather than a behavioural one: the point is that no
/// call site exists that could log one, which a test that exercises a path would
/// miss for the paths it does not reach.
///
/// `lib/common/link.dart` and `lib/application.dart` are here because a deep
/// link is the other way a `passwd=` reaches the app, and the import prompt is
/// where it would be shown or printed.
const _loxRoots = [
  'lib/lox',
  'lib/views/lox_account.dart',
  'lib/views/lox_connection.dart',
  'lib/views/lox_plans.dart',
  'lib/common/link.dart',
  'lib/application.dart',
];

/// The calls that end up in a log, a console or an exception message.
final _loggingCall = RegExp(
  r'\b(?:commonPrint\.log|print|debugPrint|Log\.(?:app|core)|'
  r'stderr\.writeln|stdout\.writeln)\s*\(',
);

/// What must never appear inside one of those calls.
final _credential = RegExp(
  r'(?:accessToken|refreshToken|\.password\b|passwd=|\.url\b)',
  caseSensitive: false,
);

Iterable<File> _sources() sync* {
  for (final root in _loxRoots) {
    final entity = FileSystemEntity.typeSync(root);
    if (entity == FileSystemEntityType.notFound) {
      fail('$root no longer exists; update this test.');
    }
    if (entity == FileSystemEntityType.file) {
      yield File(root);
      continue;
    }
    for (final file in Directory(root).listSync(recursive: true)) {
      if (file is File && file.path.endsWith('.dart')) yield file;
    }
  }
}

void main() {
  test('no LoxCloud log call mentions a token, a password or a URL', () {
    final offenders = <String>[];
    for (final file in _sources()) {
      final source = file.readAsStringSync();
      for (final match in _loggingCall.allMatches(source)) {
        // The call's arguments run to the end of its line, which is enough for
        // every call in this codebase: none spans lines with a credential in it.
        final lineEnd = source.indexOf('\n', match.start);
        final call = source.substring(
          match.start,
          lineEnd == -1 ? source.length : lineEnd,
        );
        if (_credential.hasMatch(call)) {
          final line = '\n'.allMatches(source.substring(0, match.start)).length;
          offenders.add('${p.relative(file.path)}:${line + 1}: $call');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'a credential in a log line is a credential in a bug report:\n'
          '${offenders.join('\n')}',
    );
  });

  test('the redaction helper covers the parameters a subscription uses', () {
    final source = File('lib/lox/redact.dart').readAsStringSync();

    for (final name in ['passwd', 'password', 'token', 'access_token']) {
      expect(
        source,
        contains("'$name'"),
        reason: '$name is a credential parameter and must be redacted',
      );
    }
  });

  test('no subscription URL is interpolated into a message', () {
    // A URL reaching a message is how it reaches a log or a dialog, so the
    // check is on the shape of the interpolation rather than the sink. The
    // redactor itself is the one place that builds such a string on purpose.
    final offenders = <String>[];
    for (final file in _sources()) {
      if (file.path.endsWith('redact.dart')) continue;
      final source = file.readAsStringSync();
      for (final line in source.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('//') || trimmed.startsWith('///')) continue;
        if (!trimmed.contains(r'${') && !trimmed.contains(r'$url')) continue;
        if (RegExp(r'\$\{?[a-zA-Z]*[Uu]rl').hasMatch(trimmed) &&
            !trimmed.contains('redact')) {
          offenders.add('${p.relative(file.path)}: $trimmed');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'interpolating a subscription URL needs redactLoxUrl:\n'
          '${offenders.join('\n')}',
    );
  });
}
