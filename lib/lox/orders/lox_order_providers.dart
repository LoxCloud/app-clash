import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/orders/lox_profile_writer.dart';
import 'package:fl_clash/lox/orders/managed_profile_store.dart';
import 'package:fl_clash/lox/orders/order_sync.dart';
import 'package:fl_clash/lox/web_base_url.dart';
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
final loxOrderSyncProvider = Provider<LoxOrderSync>((ref) {
  final sync = LoxOrderSync(
    client: ref.watch(loxApiClientProvider),
    writer: ref.watch(loxProfileWriterProvider),
    store: ref.watch(loxManagedProfileStoreProvider),
  );
  // Logging out drops every managed profile. Registered here so the cleanup is
  // wired the moment anything reads this provider, and removed with it.
  final repository = ref.watch(loxAuthRepositoryProvider);
  final remove = repository.addLogoutHook(sync.removeAll);
  ref.onDispose(remove);
  return sync;
});

/// What the account page shows: the last sync's orders and any message.
final class LoxOrderController extends Notifier<LoxOrderState> {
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
