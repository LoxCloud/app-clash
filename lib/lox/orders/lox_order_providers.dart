import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/orders/lox_profile_writer.dart';
import 'package:fl_clash/lox/orders/managed_profile_store.dart';
import 'package:fl_clash/lox/orders/order_sync.dart';
import 'package:fl_clash/lox/orders/subscription_fetcher.dart';
import 'package:fl_clash/lox/transport.dart';
import 'package:fl_clash/lox/web_base_url.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The `orderId <-> profileId` table.
final loxManagedProfileStoreProvider = Provider<LoxManagedProfileStore>(
  (ref) => LoxManagedProfileStore(),
);

/// Where the web panel lives, for the renew and buy links.
final loxWebBaseUrlProvider = Provider<Uri>((ref) => resolveWebBaseUrl());

/// The clock the account page reads for "days left" and "expires today".
///
/// A provider rather than `DateTime.now()` inside the widget: a test overrides
/// it to pin the remaining days, so a test that expects "12 days left" does not
/// start failing tomorrow.
final loxClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Which way the API client's most recent call left, and whether a proxy is
/// there to fall back to.
///
/// Read after a request completes rather than watched: the client is not a
/// `ChangeNotifier`, so the page asks for this each time it rebuilds and the
/// values it returns are the ones the last call left behind.
typedef LoxConnectionStatus = ({
  /// `null` before the first call in this client's life.
  LoxTransport? lastTransport,

  /// Whether a proxy is running and the fallback is switched on.
  bool proxyAvailable,
});

final loxConnectionStatusProvider = Provider<LoxConnectionStatus>((ref) {
  final client = ref.watch(loxApiClientProvider);
  // Watched so the row redraws when the proxy starts or stops, even though the
  // values themselves are read off the client.
  ref.watch(loxProxyFallbackProvider);
  ref.watch(isStartProvider);
  ref.watch(servicePausedProvider);
  ref.watch(patchClashConfigProvider.select((state) => state.mixedPort));
  return (
    lastTransport: client.lastTransport,
    proxyAvailable: loxProxyTarget(ref) != null,
  );
});

/// The bridge from the sync to FlClash's profile layer.
final loxProfileWriterProvider = Provider<LoxProfileWriter>((ref) {
  return LoxRiverpodProfileWriter(ref);
});

/// The order sync, over the shared API client.
///
/// It reads the access token from the auth repository per request, because every
/// `ProxyOrderService` method is behind the backend's `accessUser` guard.
final loxOrderSyncProvider = Provider<LoxOrderSync>((ref) {
  return LoxOrderSync(
    client: ref.watch(loxApiClientProvider),
    writer: ref.watch(loxProfileWriterProvider),
    store: ref.watch(loxManagedProfileStoreProvider),
    accessToken: () => ref.read(loxAuthRepositoryProvider).session?.accessToken,
  );
});

/// Binds the managed-subscription port, so FlClash's own refresh path — the
/// Profiles page button and the scheduled auto-update — fetches a managed
/// profile DIRECT-first instead of through the Core's proxy.
///
/// The global is cleared when this instance goes away, so it never points at a
/// client that has been closed. On a rebuild the new instance takes over
/// immediately after.
final loxManagedSubscriptionPortProvider = Provider<ManagedSubscriptionPort>((
  ref,
) {
  final store = ref.watch(loxManagedProfileStoreProvider);
  final fetcher = LoxSubscriptionFetcher(
    client: ref.watch(loxApiClientProvider),
  );
  final port = _LoxManagedSubscriptionPort(store: store, fetcher: fetcher);
  ref.onDispose(() {
    if (identical(managedSubscriptionPort, port)) {
      managedSubscriptionPort = null;
    }
  });
  return port;
});

final class _LoxManagedSubscriptionPort implements ManagedSubscriptionPort {
  const _LoxManagedSubscriptionPort({
    required this.store,
    required this.fetcher,
  });

  final LoxManagedProfileStore store;
  final LoxSubscriptionFetcher fetcher;

  @override
  Future<bool> isManaged(int profileId) => store.isManaged(profileId);

  @override
  Future<({Uint8List bytes, SubscriptionInfo? info})> fetch(Uri url) async {
    final subscription = await fetcher.fetch(url);
    return (bytes: subscription.bytes, info: subscription.info);
  }
}

/// What the account page shows: the last sync's orders and any message.
///
/// Not `final`: a widget test seeds a state that never syncs, because a real
/// request cannot complete inside `testWidgets`' fake-async zone. The sync rules
/// themselves are covered by plain `test()` files.
class LoxOrderController extends Notifier<LoxOrderState> {
  @override
  LoxOrderState build() => const LoxOrderState();

  /// Runs a sync. Safe to call repeatedly; a second call while one runs is
  /// ignored rather than queued, because the result would be the same.
  Future<void> refresh() async {
    if (state.syncing) return;
    state = state.copyWith(syncing: true, clearError: true);
    final next = await ref.read(loxOrderSyncProvider).sync();
    state = next;
  }

  /// Forgets the orders, for a logout.
  void clear() => state = const LoxOrderState();

  /// Replaces the state without syncing.
  ///
  /// For tests that need a non-empty list to prove a logout clears it, without
  /// a real request — which cannot complete in a plain test's zone.
  void seedForTest(LoxOrderState value) => state = value;
}

final loxOrderStateProvider =
    NotifierProvider<LoxOrderController, LoxOrderState>(LoxOrderController.new);

/// Wires the app's session-end cleanup and its managed-subscription port.
///
/// Both have to survive a rebuild, not just the first build. The API base URL is
/// editable at runtime — that is a feature of the account page — and changing it
/// disposes `loxApiClientProvider`, which closes its `Dio` and therefore its
/// adapter. Two things then went wrong when the binding was done once:
///
/// - `loxAuthRepositoryProvider` was rebuilt around the new client, but its
///   `_logoutHooks` were empty, so a logout stopped cleaning up managed
///   profiles. The install-once flag made it worse by preventing a re-bind.
/// - The global `managedSubscriptionPort` still held the old instance, whose
///   client was closed, so refreshing a managed profile threw a `StateError`.
///
/// So both are watched instead: every build of either provider re-binds. The
/// logout hook reads the *current* sync at call time rather than capturing the
/// one that existed when it was registered, so a rebuilt sync is what runs.
///
/// Call this from `bootstrap` right after the container is built, before the
/// first `restore()`. Calling it twice is safe.
void installLoxSessionCleanup(ProviderContainer container) {
  if (container.read(_loxCleanupInstalledProvider)) return;
  container.read(_loxCleanupInstalledProvider.notifier).mark();

  // A rebuilt repository starts with no hooks, so each one is bound as it
  // appears. The previous repository is gone with its hooks, so there is
  // nothing to unregister.
  container.listen(loxAuthRepositoryProvider, (_, repository) {
    repository.addLogoutHook(() async {
      // Read fresh: a base-URL change rebuilds the sync around a new client.
      await container.read(loxOrderSyncProvider).removeAll();
      // The order list belongs to the session that just ended; leaving it
      // would show the previous account's plans to the next one.
      container.read(loxOrderStateProvider.notifier).clear();
    });
  }, fireImmediately: true);

  container.listen(
    loxManagedSubscriptionPortProvider,
    (_, port) => managedSubscriptionPort = port,
    fireImmediately: true,
  );
}

/// Whether [installLoxSessionCleanup] already ran, so it stays idempotent.
final class _LoxCleanupInstalled extends Notifier<bool> {
  @override
  bool build() => false;

  void mark() => state = true;
}

final _loxCleanupInstalledProvider =
    NotifierProvider<_LoxCleanupInstalled, bool>(_LoxCleanupInstalled.new);
