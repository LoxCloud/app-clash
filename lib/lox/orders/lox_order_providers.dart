import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/orders/lox_profile_writer.dart';
import 'package:fl_clash/lox/orders/managed_profile_store.dart';
import 'package:fl_clash/lox/orders/order_sync.dart';
import 'package:fl_clash/lox/orders/subscription_fetcher.dart';
import 'package:fl_clash/lox/web_base_url.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The `orderId <-> profileId` table.
final loxManagedProfileStoreProvider = Provider<LoxManagedProfileStore>(
  (ref) => LoxManagedProfileStore(),
);

/// Where the web panel lives, for the renew and buy links.
final loxWebBaseUrlProvider = Provider<Uri>((ref) => resolveWebBaseUrl());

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
final loxManagedSubscriptionPortProvider = Provider<ManagedSubscriptionPort>((
  ref,
) {
  final store = ref.watch(loxManagedProfileStoreProvider);
  final fetcher = LoxSubscriptionFetcher(
    client: ref.watch(loxApiClientProvider),
  );
  return _LoxManagedSubscriptionPort(store: store, fetcher: fetcher);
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
}

final loxOrderStateProvider =
    NotifierProvider<LoxOrderController, LoxOrderState>(LoxOrderController.new);

/// Wires the managed-profile cleanup to the auth repository, once, at startup.
///
/// The hook has to exist before any `restore()`, `refresh()` or `logout()` can
/// end a session, because a session that ends without it leaves the managed
/// profiles — and possibly a running tunnel — behind. Registering it lazily from
/// [loxOrderSyncProvider] was not enough: nothing read that provider until the
/// account page was opened and the user pressed "Refresh plans", so a plain
/// logout after a restart cleaned nothing.
///
/// Call this from `bootstrap` right after the container is built, before the
/// first `restore()`. It is idempotent.
void installLoxSessionCleanup(ProviderContainer container) {
  if (container.read(_loxCleanupInstalledProvider)) return;
  container.read(_loxCleanupInstalledProvider.notifier).mark();
  final repository = container.read(loxAuthRepositoryProvider);
  final sync = container.read(loxOrderSyncProvider);
  // The hook lives as long as the container, which is what it should do: the
  // container owns the session, so it owns the cleanup for it.
  repository.addLogoutHook(() async {
    await sync.removeAll();
    // The order list belongs to the session that just ended; leaving it would
    // show the previous account's plans to the next one.
    container.read(loxOrderStateProvider.notifier).clear();
  });
}

/// Whether [installLoxSessionCleanup] already ran, so it stays idempotent.
final class _LoxCleanupInstalled extends Notifier<bool> {
  @override
  bool build() => false;

  void mark() => state = true;
}

final _loxCleanupInstalledProvider =
    NotifierProvider<_LoxCleanupInstalled, bool>(_LoxCleanupInstalled.new);
