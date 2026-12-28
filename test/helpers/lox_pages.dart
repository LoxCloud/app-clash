import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_lox_api.dart';
import 'signed_out_lox.dart';
import 'test_app.dart';
import 'test_profiles.dart';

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
  Future<LoxUser?> loadUser() async => seededUser;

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

  @override
  Future<void> loadManaged() async {}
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

Future<ProviderContainer> pumpLoxPage(
  WidgetTester tester, {
  LoxUser? user,
  bool loggedIn = false,
  LoxOrderState orderState = const LoxOrderState(synced: true),
  LoxNewsState newsState = const LoxNewsState(loaded: true),
  DateTime Function()? clock,
  bool proxyRunning = false,
  List<Profile> profiles = const [],
  FakeLoxApi? api,
  LoxDiagnostics? diagnostics,
  required Widget page,
}) async {
  final container = ProviderContainer(
    overrides: [
      ...quietLoxClient,
      profilesProvider.overrideWith(() => TestProfiles(profiles)),
      loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
      loxApiClientProvider.overrideWith(
        (ref) => LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:9')),
      ),
      // The page syncs orders once a session is in place. A real request cannot
      // complete inside testWidgets' fake-async zone, and these tests are about
      // what the page draws, so the state is seeded directly and the sync never
      // runs.
      loxOrderStateProvider.overrideWith(() => _SeededOrderState(orderState)),
      loxSessionApiProvider.overrideWithValue(api ?? FakeLoxApi()),
      if (diagnostics != null)
        loxDiagnosticsProvider.overrideWith((ref) => diagnostics),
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
      child: TestApp(child: page),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return container;
}
