import 'package:fl_clash/views/license.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('shows the whole GPL text', (tester) async {
    final container = containerFor(tester);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LicenseView()),
      ),
    );
    await tester.runAsync(() => rootBundle.loadString('LICENSE'));
    await tester.pumpAndSettle();

    expect(find.textContaining('GNU GENERAL PUBLIC LICENSE'), findsWidgets);
    await tester.scrollUntilVisible(
      find.textContaining('why-not-lgpl.html'),
      4000,
      scrollable: find.byType(Scrollable).first,
    );
  });
}
