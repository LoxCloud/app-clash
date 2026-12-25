import 'package:fl_clash/common/common.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => loadAppLocalizations(const Locale('en')));

  test('a Developer build names itself in the window title', () {
    for (final locale in const [Locale('en'), Locale('zh')]) {
      loadAppLocalizations(locale);
      expect(appTitle(developerBuild: true), '$brandName Developer');
    }
  });

  test('any other build keeps the plain brand name', () {
    expect(appTitle(developerBuild: false), brandName);
  });

  test('the window title shows the brand, not the protocol name', () {
    expect(brandName, 'LoxCloud');
    expect(
      appTitle(developerBuild: false),
      isNot(appName),
      reason: 'appName is what the Core and Helper match on',
    );
  });
}
