import 'dart:async';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/client/client_config.dart';
import 'package:fl_clash/lox/lines/lox_line.dart';
import 'package:fl_clash/lox/lines/lox_line_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/orders/lox_profile_writer.dart';
import 'package:fl_clash/lox/orders/managed_profile_store.dart';
import 'package:fl_clash/lox/orders/order_sync.dart';
import 'package:fl_clash/lox/orders/subscription_fetcher.dart';
import 'package:fl_clash/lox/rpc_exception.dart';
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
final loxWebBaseUrlProvider = Provider<Uri>(
  (ref) => resolveWebBaseUrl(published: ref.watch(loxConfigProvider).dashUrl),
);

final loxClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

typedef LoxConnectionStatus = ({
  LoxTransport? lastTransport,
  bool proxyRunning,
});

final loxConnectionStatusProvider = Provider<LoxConnectionStatus>((ref) {
  final lastTransport = ref.watch(loxApiClientProvider).lastTransport;
  lastTransport.addListener(ref.invalidateSelf);
  ref.onDispose(() => lastTransport.removeListener(ref.invalidateSelf));
  // loxRunningProxy only reads these.
  ref.watch(isStartProvider);
  ref.watch(servicePausedProvider);
  ref.watch(patchClashConfigProvider.select((state) => state.mixedPort));
  return (
    lastTransport: lastTransport.value,
    proxyRunning: loxRunningProxy(ref) != null,
  );
});

/// The bridge from the sync to FlClash's profile layer.
final loxProfileWriterProvider = Provider<LoxProfileWriter>((ref) {
  return LoxRiverpodProfileWriter(ref);
});

/// The order sync, over the shared API client.
///
/// It reads the access token from the auth repository per request, because every
/// call it makes is user-scoped.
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
    accessToken: () async {
      final repository = ref.read(loxAuthRepositoryProvider);
      // The scheduled update can run before anything restored the session.
      if (!repository.isLoggedIn) await repository.restore();
      return repository.session?.accessToken;
    },
  );
  final port = _LoxManagedSubscriptionPort(
    store: store,
    fetcher: fetcher,
    writer: ref.watch(loxProfileWriterProvider),
    saveLines: ref.read(loxLinesProvider.notifier).save,
  );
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
    required this.writer,
    required this.saveLines,
  });

  final LoxManagedProfileStore store;
  final LoxSubscriptionFetcher fetcher;
  final LoxProfileWriter writer;
  final Future<void> Function(int profileId, Map<String, LoxLine> lines)
  saveLines;

  @override
  Future<bool> isManaged(int profileId) => store.isManaged(profileId);

  @override
  Future<({Uint8List? bytes, SubscriptionInfo info})> fetch(
    int profileId,
  ) async {
    final orderId = await store.orderIdFor(profileId);
    if (orderId == null) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.notFound,
        message: 'The profile no longer belongs to an order.',
      );
    }
    final subscription = await fetcher.fetch(
      orderId,
      held: await writer.read(profileId),
    );
    await saveLines(profileId, subscription.lines);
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

  Future<void>? _running;

  /// Runs a sync. Safe to call repeatedly; a second call while one runs joins
  /// it rather than queueing, because the result would be the same.
  Future<void> refresh() =>
      _running ??= _sync().whenComplete(() => _running = null);

  /// Syncs what a change on the server left behind, which a sync already under
  /// way may have read too early to see.
  Future<void> resync() async {
    await _running;
    if (ref.mounted) await refresh();
  }

  void setUnreadMessages(int count) =>
      state = state.copyWith(unreadMessages: count < 0 ? 0 : count);

  Future<void> _sync() async {
    state = state.copyWith(syncing: true, clearError: true);
    try {
      final next = await ref.read(loxOrderSyncProvider).sync();
      state = next.synced
          ? next
          : state.copyWith(managed: next.managed, error: next.error);
    } finally {
      state = state.copyWith(syncing: false);
    }
  }

  /// Reads which profiles are managed, which a launch knows before any sync.
  Future<void> loadManaged() async {
    final managed = await ref.read(loxManagedProfileStoreProvider).read();
    state = state.copyWith(managed: managed);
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

/// Restores the stored session once for every page that shows the account, and
/// again when a new API address rebuilds the repository.
final loxSessionRestoreProvider = FutureProvider<void>((ref) async {
  final repository = ref.watch(loxAuthRepositoryProvider);
  await ref.read(loxOrderStateProvider.notifier).loadManaged();
  await repository.restore();
  if (!ref.mounted || !repository.isLoggedIn) return;
  void sync() => unawaited(ref.read(loxOrderStateProvider.notifier).refresh());
  // A new config is checked by the Core, which is not up before this.
  if (ref.read(initProvider)) {
    sync();
  } else {
    ref.listen(initProvider, (_, ready) {
      if (ready) sync();
    });
  }
}, retry: (_, _) => null);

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
