import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

void main() {
  for (final language in ['en', 'zh', 'ja', 'ru', 'fr', 'es', 'ko']) {
    test('the $language notice names what LoxCloud and others receive', () {
      final arb = jsonDecode(_read('arb/intl_$language.arb')) as Map;
      String text(String key) => arb[key] as String;

      expect(arb, isNot(contains('disclaimerNoServiceStatement')));
      expect(
        text('disclaimerServiceDataContent').split('\n\n'),
        hasLength(5),
        reason: 'requests, plans and nodes, orders, tickets, contact',
      );
      expect(
        text('disclaimerServiceDataContent'),
        contains('support@loxcloud.com'),
      );
      for (final party in ['WebDAV', 'Cloudflare', 'ip-api.com', 'GitHub']) {
        expect(text('disclaimerPrivacyContent'), contains(party));
      }
    });
  }

  test('support, security and downloads lead to LoxCloud', () {
    for (final path in [
      '.github/ISSUE_TEMPLATE/config.yml',
      '.github/ISSUE_TEMPLATE/bug_report.yml',
      '.github/ISSUE_TEMPLATE/feature_request.yml',
      'site/index.html',
      'site/assets/app.js',
      'linux/packaging/deb/make_config.yaml',
      'linux/packaging/rpm/make_config.yaml',
    ]) {
      final text = _read(path);
      expect(text, isNot(contains('concord-net/FlClash')), reason: path);
      expect(text, isNot(contains('chen08209@')), reason: path);
      expect(text, isNot(contains('chen08209.github.io')), reason: path);
    }
    expect(_read('SECURITY.md'), contains('LoxCloud/app-clash/security'));
    expect(
      _read('linux/packaging/rpm/make_config.yaml'),
      contains('license: GPL-3.0-only'),
    );
  });
}
