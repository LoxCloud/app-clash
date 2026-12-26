import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/lox_account.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/linear_progress.dart';
import 'package:prism_ui/switch.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';

/// A repository whose session is already in place, so the page renders the
/// signed-in branch without a request.
///
/// A real socket does not complete inside `testWidgets`' fake-async zone, so the
/// HTTP paths are covered by `test/lox/auth/` instead, which runs as plain
/// `test()`; these tests are about what the page draws.
final class _SeededAuth extends LoxAuthRepository {
  _SeededAuth({
    required super.client,
    required super.store,
    this.seededUser,
    this.seededLoggedIn = false,
  });

  final LoxUser? seededUser;

  /// Whether a session exists even though [seededUser] is null, which is the
  /// "logged in but GetMe failed" state.
  final bool seededLoggedIn;

  final InMemoryLoxTokenStore _seededStore = InMemoryLoxTokenStore();

  @override
  Future<LoxUser?> restore() async => seededUser;

  @override
  LoxUser? get user => seededUser;

  @override
  bool get isLoggedIn => seededUser != null || seededLoggedIn;

  @override
  Future<void> logout() async {
    await _seededStore.clear();
    await super.logout();
  }
}

/// An order state that never syncs: the tests here are about the page.
final class _SeededOrderState extends LoxOrderController {
  _SeededOrderState(this.seeded);

  final LoxOrderState seeded;

  @override
  LoxOrderState build() => seeded;

  @override
  Future<void> refresh() async {}
}

/// A news state that never loads, for the same reason.
final class _SeededNewsState extends LoxNewsController {
  _SeededNewsState(this.seeded);

  final LoxNewsState seeded;

  @override
  LoxNewsState build() => seeded;

  @override
  Future<void> refresh() async {}
}

Future<ProviderContainer> pumpAccount(
  WidgetTester tester, {
  LoxUser? user,
  bool loggedIn = false,
  LoxOrderState orderState = const LoxOrderState(),
  LoxNewsState newsState = const LoxNewsState(loaded: true),
  DateTime Function()? clock,
  bool proxyRunning = false,
}) async {
  final container = ProviderContainer(
    overrides: [
      loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
      loxApiClientProvider.overrideWith(
        (ref) => LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:9')),
      ),
      // The page syncs orders once a session is in place. A real request cannot
      // complete inside testWidgets' fake-async zone, and these tests are about
      // what the page draws, so the state is seeded directly and the sync never
      // runs.
      loxOrderStateProvider.overrideWith(() => _SeededOrderState(orderState)),
      loxNewsStateProvider.overrideWith(() => _SeededNewsState(newsState)),
      if (proxyRunning) isStartProvider.overrideWithValue(true),
      if (clock != null) loxClockProvider.overrideWithValue(clock),
      if (user != null || loggedIn)
        loxAuthRepositoryProvider.overrideWith(
          (ref) => _SeededAuth(
            client: ref.watch(loxApiClientProvider),
            store: ref.watch(loxTokenStoreProvider),
            seededUser: user,
            seededLoggedIn: loggedIn,
          ),
        ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const TestApp(child: LoxAccountView()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return container;
}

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

  testWidgets('shows the sign-in form when nobody is logged in', (
    tester,
  ) async {
    await pumpAccount(tester);

    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('6-digit code'), findsNothing);
    expect(find.text('Sign out'), findsNothing);
  });

  testWidgets('offers the API address, reset and the proxy fallback', (
    tester,
  ) async {
    await pumpAccount(tester);

    expect(find.text('Connection'), findsOneWidget);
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
    await pumpAccount(tester);

    expect(find.text(defaultApiBaseUrl), findsWidgets);
  });

  testWidgets('turning the fallback off updates the provider', (tester) async {
    final container = await pumpAccount(tester);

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
    final container = await pumpAccount(tester);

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
    final container = await pumpAccount(tester);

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
    final container = await pumpAccount(tester);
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
      await pumpAccount(tester, user: user);

      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('a@b.test'), findsOneWidget);
      expect(find.text('9.5'), findsOneWidget);
      expect(find.text('On'), findsOneWidget, reason: '2FA is on');
      expect(find.text('Yes'), findsOneWidget, reason: 'the email is verified');
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('offers the buy, renew and ticket links', (tester) async {
      await pumpAccount(tester, user: user);

      expect(find.text('Plans'), findsOneWidget);
      expect(find.text('Top up / buy a plan'), findsOneWidget);
      expect(find.text('Support tickets'), findsOneWidget);
      expect(find.text('Refresh plans'), findsOneWidget);
    });

    testWidgets('shows the empty state when there is no order', (tester) async {
      await pumpAccount(tester, user: user);

      expect(find.text('No plan yet'), findsOneWidget);
      expect(find.text('Renew your plan'), findsNothing);
    });

    testWidgets('a session whose GetMe failed offers retry and sign out', (
      tester,
    ) async {
      // loggedIn but no user: the account could not be loaded.
      await pumpAccount(tester, user: null, loggedIn: true);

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
      await pumpAccount(tester, user: user);

      expect(find.text('Password'), findsNothing);
      expect(find.text('Email'), findsNothing);
    });

    testWidgets('signing out returns to the form', (tester) async {
      await pumpAccount(tester, user: user);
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
      await pumpAccount(
        tester,
        user: const LoxUser(id: '2', email: 'plain@b.test'),
      );

      expect(find.text('plain'), findsOneWidget);
    });

    testWidgets('shows a live plan traffic figure and its progress bar', (
      tester,
    ) async {
      await pumpAccount(
        tester,
        user: user,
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
      await pumpAccount(
        tester,
        user: user,
        orderState: LoxOrderState(
          orders: [_liveOrder(expireTime: DateTime(2027, 1, 7))],
        ),
        clock: () => _now,
      );

      expect(find.text('12 days left'), findsOneWidget);
    });

    testWidgets('says today for a plan that expires today', (tester) async {
      await pumpAccount(
        tester,
        user: user,
        orderState: LoxOrderState(
          orders: [_liveOrder(expireTime: DateTime(2026, 12, 26, 23))],
        ),
        clock: () => _now,
      );

      expect(find.text('Expires today'), findsOneWidget);
    });

    testWidgets('says no expiry for a plan with no end date', (tester) async {
      await pumpAccount(
        tester,
        user: user,
        orderState: LoxOrderState(orders: [_liveOrder()]),
        clock: () => _now,
      );

      expect(find.text('No expiry'), findsOneWidget);
    });

    testWidgets('marks a plan that ran out of traffic', (tester) async {
      await pumpAccount(
        tester,
        user: user,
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
      await pumpAccount(
        tester,
        user: user,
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
      await pumpAccount(
        tester,
        user: user,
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
      expect(find.text('2 orders have ended.'), findsOneWidget);
      expect(find.text('Order #9'), findsOneWidget);
      expect(find.text('Order #10'), findsOneWidget);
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
      await pumpAccount(
        tester,
        user: user,
        orderState: const LoxOrderState(
          orders: [LoxOrder(id: '9', status: LoxOrderStatus.expired)],
        ),
        clock: () => _now,
      );

      // "Renew your plan" already says it; a second list of the same orders
      // would read as a different problem.
      expect(find.text('Renew your plan'), findsOneWidget);
      expect(find.text('Past plans'), findsNothing);
      expect(find.text('Order #9'), findsNothing);
    });
  });

  group('the connection section', () {
    testWidgets('names the default address as the default', (tester) async {
      await pumpAccount(tester);

      expect(find.text('API address'), findsOneWidget);
      expect(find.text('Default'), findsOneWidget);
    });

    testWidgets('names a saved address as saved on this device', (
      tester,
    ) async {
      final container = await pumpAccount(tester);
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
      await pumpAccount(tester);

      expect(find.text('Last request'), findsOneWidget);
      expect(
        find.text('Not yet requested. Direct only: the proxy is not running.'),
        findsOneWidget,
      );
    });

    testWidgets('follows the client from one request to the next', (
      tester,
    ) async {
      final container = await pumpAccount(tester);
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
      final container = await pumpAccount(tester, proxyRunning: true);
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
      await pumpAccount(tester);

      expect(
        find.textContaining('The proxy is not running'),
        findsWidgets,
        reason: 'the toggle explains why it cannot help right now',
      );
    });
  });
}
