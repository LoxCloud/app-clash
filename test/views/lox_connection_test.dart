import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_connection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/switch.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/lox_pages.dart';

void main() {
  setUp(() async {
    // The API address is saved through preferences; without a backing store the
    // write never completes and the page would hang on it.
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
  });

  testWidgets('offers the API address, reset and the proxy fallback', (
    tester,
  ) async {
    await pumpLoxPage(tester, page: const LoxConnectionView());

    expect(find.text('API address'), findsOneWidget);
    expect(find.text('Save address'), findsOneWidget);
    expect(find.text('Reset to default'), findsOneWidget);
    expect(find.text('Fall back to the proxy'), findsOneWidget);
    expect(
      tester.widget<Switch>(find.byType(Switch)).value,
      isTrue,
      reason: 'the fallback is on by default',
    );
  });

  testWidgets('shows the default API address', (tester) async {
    await pumpLoxPage(tester, page: const LoxConnectionView());

    expect(find.text(defaultApiBaseUrl), findsWidgets);
  });

  testWidgets('turning the fallback off updates the provider', (tester) async {
    final container = await pumpLoxPage(
      tester,
      page: const LoxConnectionView(),
    );

    // The row sits at the bottom of the scroll view, so it has to be scrolled
    // into view before the switch is hit-testable.
    await tester.ensureVisible(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(container.read(loxProxyFallbackProvider), isFalse);
  });

  testWidgets('refuses an API address that is not http(s)', (tester) async {
    final container = await pumpLoxPage(
      tester,
      page: const LoxConnectionView(),
    );

    await tester.enterText(find.byType(EditableText).last, 'not a url');
    // The Connection section is the last one on the page, so its rows have to
    // be scrolled into view before they are hit-testable.
    await tester.ensureVisible(find.text('Save address'));
    await tester.pump();
    await tester.tap(find.text('Save address'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('That is not an http(s) address.'), findsOneWidget);
    expect(
      container.read(loxApiBaseUrlProvider),
      Uri.parse(defaultApiBaseUrl),
      reason: 'a rejected value leaves the address alone',
    );
  });

  testWidgets('accepts and stores an http address', (tester) async {
    final container = await pumpLoxPage(
      tester,
      page: const LoxConnectionView(),
    );

    await tester.enterText(
      find.byType(EditableText).last,
      'https://staging.example.test',
    );
    await tester.ensureVisible(find.text('Save address'));
    await tester.pump();
    await tester.tap(find.text('Save address'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      container.read(loxApiBaseUrlProvider),
      Uri.parse('https://staging.example.test'),
    );
  });

  testWidgets('reset returns the address to the default', (tester) async {
    final container = await pumpLoxPage(
      tester,
      page: const LoxConnectionView(),
    );
    await container
        .read(loxApiBaseUrlProvider.notifier)
        .set('https://staging.example.test');
    await tester.pump();

    await tester.ensureVisible(find.text('Reset to default'));
    await tester.pump();
    await tester.tap(find.text('Reset to default'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(container.read(loxApiBaseUrlProvider), Uri.parse(defaultApiBaseUrl));
  });

  group('the connection section', () {
    testWidgets('names the default address as the default', (tester) async {
      await pumpLoxPage(tester, page: const LoxConnectionView());

      expect(find.text('API address'), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
    });

    testWidgets('names a saved address as saved on this device', (
      tester,
    ) async {
      final container = await pumpLoxPage(
        tester,
        page: const LoxConnectionView(),
      );
      await container
          .read(loxApiBaseUrlProvider.notifier)
          .set('https://staging.example.test');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Saved on this device'), findsOneWidget);
      expect(find.text('Default'), findsNothing);
    });

    testWidgets('says no request has been made yet, and that the proxy is '
        'not running', (tester) async {
      await pumpLoxPage(tester, page: const LoxConnectionView());

      expect(find.text('Last request'), findsOneWidget);
      expect(
        find.text('Not yet requested. Direct only: the proxy is not running.'),
        findsOneWidget,
      );
    });

    testWidgets('follows the client from one request to the next', (
      tester,
    ) async {
      final container = await pumpLoxPage(
        tester,
        page: const LoxConnectionView(),
      );
      final client = container.read(loxApiClientProvider);
      expect(find.text('Direct'), findsNothing);

      await tester.runAsync(() async {
        await expectLater(
          client.unary('api.v1.StatusService', 'GetStatus'),
          throwsA(isA<LoxRpcException>()),
        );
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Direct'), findsOneWidget);
    });

    testWidgets('a fallback switched off does not read as a stopped proxy', (
      tester,
    ) async {
      final container = await pumpLoxPage(
        tester,
        proxyRunning: true,
        page: const LoxConnectionView(),
      );
      expect(
        find.text('Not yet requested. Direct first, proxy as fallback.'),
        findsOneWidget,
      );

      container.read(loxProxyFallbackProvider.notifier).set(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Not yet requested. Direct only.'), findsOneWidget);
      expect(find.textContaining('The proxy is not running'), findsNothing);
    });

    testWidgets('says the fallback has nothing to fall back to', (
      tester,
    ) async {
      await pumpLoxPage(tester, page: const LoxConnectionView());

      expect(
        find.textContaining('The proxy is not running'),
        findsWidgets,
        reason: 'the toggle explains why it cannot help right now',
      );
    });
  });
}
