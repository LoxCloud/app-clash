import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_account.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/lox_pages.dart';

void main() {
  setUp(() async {
    // The API address is saved through preferences; without a backing store the
    // write never completes and the page would hang on it.
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
  });

  testWidgets('shows the sign-in form when nobody is logged in', (
    tester,
  ) async {
    await pumpLoxPage(tester, page: const LoxAccountView());

    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('6-digit code'), findsNothing);
    expect(find.text('Sign out'), findsNothing);
  });

  group('a signed-in page', () {
    const user = LoxUser(
      id: '1',
      email: 'a@b.test',
      name: 'Ada',
      money: 9.5,
      is2faEnabled: true,
      isEmailVerify: true,
    );

    testWidgets('shows the account details', (tester) async {
      await pumpLoxPage(tester, page: const LoxAccountView(), user: user);

      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('a@b.test'), findsOneWidget);
      expect(find.text('¥9.50'), findsOneWidget);
      expect(
        find.text('Two-factor authentication · On'),
        findsOneWidget,
        reason: '2FA is on',
      );
      expect(find.text('Yes'), findsOneWidget, reason: 'the email is verified');
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('a session whose GetMe failed offers retry and sign out', (
      tester,
    ) async {
      // loggedIn but no user: the account could not be loaded.
      await pumpLoxPage(
        tester,
        page: const LoxAccountView(),
        user: null,
        loggedIn: true,
      );

      expect(find.text('Could not load your account'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      expect(
        find.text('Loading your account…'),
        findsNothing,
        reason: 'a spinner with no way out is the bug this covers',
      );
    });

    testWidgets('shows no sign-in form once signed in', (tester) async {
      await pumpLoxPage(tester, page: const LoxAccountView(), user: user);

      expect(find.text('Password'), findsNothing);
      expect(find.text('Email'), findsNothing);
    });

    testWidgets('signing out returns to the form', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.resetPhysicalSize);
      await pumpLoxPage(tester, page: const LoxAccountView(), user: user);
      expect(find.text('Sign out'), findsOneWidget);

      await tester.tap(find.text('Sign out'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Password'), findsOneWidget);
      expect(find.text('Sign out'), findsNothing);
    });

    testWidgets('falls back to the email local part when there is no name', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        page: const LoxAccountView(),
        user: const LoxUser(id: '2', email: 'plain@b.test'),
      );

      expect(find.text('plain'), findsOneWidget);
    });
  });

  testWidgets('the account tab holds support and the advanced settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    addTearDown(tester.view.reset);
    await pumpLoxPage(tester, page: const LoxAccountView());

    expect(find.text('Support tickets'), findsOneWidget);
    expect(find.text('Advanced settings'), findsOneWidget);
  });
}
