import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LoxPlanPhase {
  signedOut,
  loading,
  failed,
  noPlan,
  ended,
  exhausted,
  active,

  /// The account has a plan, but a profile of the user's own is selected.
  unselected,
}

/// What the home page says about the plan, and what it offers to do.
final class LoxPlanStatus {
  const LoxPlanStatus(
    this.phase, {
    this.label = '',
    this.traffic,
    this.expiry,
    this.error,
    this.profileId,
  });

  final LoxPlanPhase phase;
  final String label;
  final LoxTrafficSummary? traffic;
  final LoxExpirySummary? expiry;

  /// Why the last sync failed; the figures are then the last known ones.
  final String? error;

  /// The profile to select, when [phase] is [LoxPlanPhase.unselected].
  final int? profileId;
}

/// Null when LoxCloud has nothing to say, as for someone who signed out and
/// runs a profile of their own.
LoxPlanStatus? loxPlanStatusOf({
  required LoxAccount account,
  required bool restoring,
  required LoxOrderState orders,
  required Profile? profile,
  required DateTime now,
}) {
  final managed = orders.managed
      .where((entry) => entry.profileId == profile?.id)
      .firstOrNull;
  if (profile != null && managed != null) {
    // The profile's own figures move with every refresh, and are there offline.
    final info = profile.subscriptionInfo;
    final order = LoxOrder(
      id: managed.orderId,
      status: LoxOrderStatus.active,
      upload: info?.upload,
      download: info?.download,
      total: info?.total,
      expireTime: info?.expireDate,
    );
    final traffic = LoxTrafficSummary.of(order);
    final ended = order.expireTime?.isBefore(now) ?? false;
    return LoxPlanStatus(
      ended
          ? LoxPlanPhase.ended
          : traffic.isExhausted
          ? LoxPlanPhase.exhausted
          : LoxPlanPhase.active,
      label: profile.label,
      traffic: traffic,
      expiry: LoxExpirySummary.of(order, now: now),
      error: orders.error,
    );
  }
  final ownProfile = profile != null;
  if (!account.loggedIn) {
    if (ownProfile) return null;
    return LoxPlanStatus(
      restoring ? LoxPlanPhase.loading : LoxPlanPhase.signedOut,
    );
  }
  if (orders.managed.firstOrNull case final entry?
      when orders.activeOrders.isNotEmpty) {
    return LoxPlanStatus(
      LoxPlanPhase.unselected,
      label: entry.label,
      profileId: entry.profileId,
    );
  }
  if (orders.hasOnlyInactive) return const LoxPlanStatus(LoxPlanPhase.ended);
  if (ownProfile) return null;
  if (orders.error case final error? when !orders.syncing) {
    return LoxPlanStatus(LoxPlanPhase.failed, error: error);
  }
  return LoxPlanStatus(
    orders.synced && orders.isEmpty
        ? LoxPlanPhase.noPlan
        : LoxPlanPhase.loading,
  );
}

final loxPlanStatusProvider = Provider<LoxPlanStatus?>((ref) {
  final profileId = ref.watch(currentProfileIdProvider);
  return loxPlanStatusOf(
    account: ref.watch(loxAccountProvider),
    restoring: ref.watch(loxSessionRestoreProvider).isLoading,
    orders: ref.watch(loxOrderStateProvider),
    profile: ref.watch(
      profilesProvider.select((profiles) => profiles.getProfile(profileId)),
    ),
    now: ref.watch(loxClockProvider)(),
  );
});
