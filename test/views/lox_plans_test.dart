import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/lox_plans.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/lox_pages.dart';

/// A live order with a 1 GiB / 10 GiB traffic figure and an expiry 12 days out.
LoxOrder _liveOrder({
  String id = '7',
  int used = 1024 * 1024 * 1024,
  int total = 10 * 1024 * 1024 * 1024,
  DateTime? expireTime,
}) {
  return LoxOrder(
    id: id,
    status: LoxOrderStatus.active,
    upload: used ~/ 2,
    download: used - used ~/ 2,
    total: total,
    expireTime: expireTime,
  );
}

final _now = DateTime(2026, 12, 26, 12);

void main() {
  setUp(() async {
    // The API address is saved through preferences; without a backing store the
    // write never completes and the page would hang on it.
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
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

    testWidgets('offers the buy, renew and ticket links', (tester) async {
      await pumpLoxPage(tester, user: user, page: const LoxPlansView());

      expect(find.text('Plans'), findsOneWidget);
      expect(find.text('Top up / buy a plan'), findsOneWidget);
      expect(find.text('Refresh plans'), findsOneWidget);
    });

    testWidgets('shows the empty state when there is no order', (tester) async {
      await pumpLoxPage(tester, user: user, page: const LoxPlansView());

      expect(find.text('No plan yet'), findsOneWidget);
      expect(find.text('Renew your plan'), findsNothing);
    });

    testWidgets('shows a live plan traffic figure and its progress bar', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(
          orders: [_liveOrder(expireTime: DateTime(2027, 1, 7))],
        ),
        clock: () => _now,
      );

      expect(find.text('1GB / 10GB'), findsOneWidget);
      expect(
        find.byType(LinearProgressIndicator),
        findsOneWidget,
        reason: 'a capped plan gets a bar',
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(0.1, 1e-9));
    });

    testWidgets('shows the days left, counted from the injected clock', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(
          orders: [_liveOrder(expireTime: DateTime(2027, 1, 7))],
        ),
        clock: () => _now,
      );

      expect(find.text('12 days left'), findsOneWidget);
    });

    testWidgets('says today for a plan that expires today', (tester) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(
          orders: [_liveOrder(expireTime: DateTime(2026, 12, 26, 23))],
        ),
        clock: () => _now,
      );

      expect(find.text('Expires today'), findsOneWidget);
    });

    testWidgets('says no expiry for a plan with no end date', (tester) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(orders: [_liveOrder()]),
        clock: () => _now,
      );

      expect(find.text('No expiry'), findsOneWidget);
    });

    testWidgets('marks a plan that ran out of traffic', (tester) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(
          orders: [
            _liveOrder(
              used: 10 * 1024 * 1024 * 1024,
              expireTime: DateTime(2027, 1, 7),
            ),
          ],
        ),
        clock: () => _now,
      );

      expect(
        find.text('12 days left · Out of traffic'),
        findsOneWidget,
        reason: 'the expiry is still worth showing beside the exhausted note',
      );
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, 1.0);
    });

    testWidgets('draws no bar for a plan the backend reports no cap for', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: const LoxOrderState(
          orders: [
            LoxOrder(
              id: '8',
              status: LoxOrderStatus.active,
              upload: 10,
              download: 10,
            ),
          ],
        ),
        clock: () => _now,
      );

      expect(find.text('20B'), findsOneWidget);
      expect(
        find.byType(LinearProgressIndicator),
        findsNothing,
        reason: 'a bar with no denominator would be a made-up percentage',
      );
    });

    testWidgets('lists past plans beside a live one, not instead of it', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: LoxOrderState(
          orders: [
            _liveOrder(expireTime: DateTime(2027, 1, 7)),
            const LoxOrder(id: '9', status: LoxOrderStatus.expired),
            const LoxOrder(id: '10', status: LoxOrderStatus.cancelled),
          ],
        ),
        clock: () => _now,
      );

      expect(find.text('Past plans'), findsOneWidget);
      expect(find.text('LoxCloud #9'), findsOneWidget);
      expect(find.text('LoxCloud #10'), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(
        find.text('Renew your plan'),
        findsNothing,
        reason: 'a live plan means this is not the renew case',
      );
    });

    testWidgets('does not repeat past plans when nothing is live', (
      tester,
    ) async {
      await pumpLoxPage(
        tester,
        user: user,
        page: const LoxPlansView(),
        orderState: const LoxOrderState(
          orders: [LoxOrder(id: '9', status: LoxOrderStatus.expired)],
        ),
        clock: () => _now,
      );

      // "Renew your plan" already says it; a second list of the same orders
      // would read as a different problem.
      expect(find.text('Renew your plan'), findsOneWidget);
      expect(find.text('Past plans'), findsNothing);
      expect(find.text('LoxCloud #9'), findsNothing);
    });
  });

  group('switching plans', () {
    const user = LoxUser(id: '1', email: 'a@b.test');

    Future<ProviderContainer> pumpTwoPlans(
      WidgetTester tester, {
      required List<Profile> profiles,
    }) => pumpLoxPage(
      tester,
      user: user,
      page: const LoxPlansView(),
      profiles: profiles,
      orderState: LoxOrderState(
        synced: true,
        orders: [
          _liveOrder(),
          _liveOrder(id: '8'),
        ],
        managed: const [
          LoxManagedProfile(orderId: '7', profileId: 70, label: 'LoxCloud #7'),
          LoxManagedProfile(orderId: '8', profileId: 80, label: 'LoxCloud #8'),
        ],
      ),
      clock: () => _now,
    );

    Finder checkIn(String plan) => find.descendant(
      of: find.widgetWithText(ListItem, plan),
      matching: find.byType(SelectionCheck),
    );

    testWidgets('a tap selects the plan and moves the check', (tester) async {
      final container = await pumpTwoPlans(
        tester,
        profiles: const [
          Profile(id: 70, autoUpdateDuration: Duration.zero),
          Profile(id: 80, autoUpdateDuration: Duration.zero),
        ],
      );
      expect(find.byType(SelectionCheck), findsNothing);

      await tester.tap(find.text('LoxCloud #7'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), 70);
      expect(checkIn('LoxCloud #7'), findsOneWidget);

      await tester.tap(find.text('LoxCloud #8'));
      await tester.pumpAndSettle();
      expect(container.read(currentProfileIdProvider), 80);
      expect(checkIn('LoxCloud #7'), findsNothing);
      expect(checkIn('LoxCloud #8'), findsOneWidget);
      expect(find.text('Manage orders'), findsOneWidget);
    });

    testWidgets('a plan whose profile is gone cannot be selected', (
      tester,
    ) async {
      final container = await pumpTwoPlans(
        tester,
        profiles: const [Profile(id: 70, autoUpdateDuration: Duration.zero)],
      );
      expect(
        find.text('Not synced yet. Refresh plans to use it.'),
        findsOneWidget,
      );

      await tester.tap(find.text('LoxCloud #8'));
      await tester.pumpAndSettle();

      expect(container.read(currentProfileIdProvider), isNull);
      expect(find.byType(SelectionCheck), findsNothing);
    });
  });

  testWidgets('signed out, the plans page leads to the account tab', (
    tester,
  ) async {
    final container = await pumpLoxPage(tester, page: const LoxPlansView());

    expect(find.text('Refresh plans'), findsNothing);
    await tester.tap(find.text('Sign in'));

    expect(container.read(currentPageLabelProvider), PageLabel.account);
  });

  testWidgets('a failed sync does not read as having no plan', (tester) async {
    await pumpLoxPage(
      tester,
      user: const LoxUser(id: '1', email: 'a@b.test'),
      page: const LoxPlansView(),
      orderState: const LoxOrderState(error: 'offline'),
    );

    expect(find.text('offline'), findsOneWidget);
    expect(find.text('No plan yet'), findsNothing);
  });
}
