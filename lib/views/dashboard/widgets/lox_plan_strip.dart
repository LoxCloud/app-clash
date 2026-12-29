import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/lox_billing.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'profile_detail.dart';

typedef _Row = ({Glyph glyph, String title, String? detail, VoidCallback? go});

/// Without a profile there is nothing to connect through, so the start button
/// goes where one comes from. Returns whether it did.
bool openPlansWithoutProfile(WidgetRef ref) {
  if (ref.read(currentProfileIdProvider) != null) return false;
  ref
      .read(currentPageLabelProvider.notifier)
      .toPage(
        ref.read(loxAccountProvider).loggedIn
            ? PageLabel.plans
            : PageLabel.account,
      );
  return true;
}

class LoxPlanStrip extends ConsumerWidget {
  const LoxPlanStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(loxConfigProvider);
    final update = ref.watch(loxClientUpdateProvider).value;
    final status = ref.watch(loxPlanStatusProvider);
    final l10n = context.appLocalizations;
    final rows = <_Row>[
      if (update != null && update.forced)
        (
          glyph: AppGlyphs.warning,
          title: l10n.loxUpdateRequired,
          detail: l10n.loxUpdateRequiredTip(update.version),
          go: openLoxUpdate(update),
        ),
      if (config.maintenance)
        (
          glyph: AppGlyphs.wrench,
          title: l10n.loxMaintenance,
          detail: config.maintenanceMessage.isEmpty
              ? l10n.loxMaintenanceTip
              : config.maintenanceMessage,
          go: () => ref.invalidate(loxClientConfigProvider),
        ),
      ?_ownProfileRow(context, ref, status),
      if (status != null)
        _planRow(context, ref, status, payment: config.allows('payment')),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: generateSection(
        items: [
          for (final (:glyph, :title, :detail, :go) in rows)
            ListItem(
              leading: GlyphIcon(glyph),
              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: detail == null
                  ? null
                  : Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: go,
            ),
        ],
      ),
    );
  }

  _Row? _ownProfileRow(
    BuildContext context,
    WidgetRef ref,
    LoxPlanStatus? status,
  ) {
    final profile = ref.watch(currentProfileProvider);
    if (profile == null || status?.traffic != null) return null;
    final info = profile.subscriptionInfo;
    // Until the session is back, a plan's profile cannot be told from others.
    final restoring = ref.watch(loxSessionRestoreProvider).isLoading;
    return (
      glyph: AppGlyphs.profiles,
      title: profile.realLabel,
      detail: restoring
          ? null
          : [
              context.appLocalizations.loxOwnProfile,
              if (info != null && info.total > 0)
                [
                  (info.upload + info.download).traffic.show,
                  info.total.traffic.show,
                ].join(' / '),
            ].join(' · '),
      go: () => showProfilesSheet(context),
    );
  }

  _Row _planRow(
    BuildContext context,
    WidgetRef ref,
    LoxPlanStatus status, {
    required bool payment,
  }) {
    final l10n = context.appLocalizations;
    void show(PageLabel page) =>
        ref.read(currentPageLabelProvider.notifier).toPage(page);
    void plans() => show(PageLabel.plans);
    void refresh() =>
        unawaited(ref.read(loxOrderStateProvider.notifier).refresh());
    void store() => unawaited(
      showNestedExtend<void>(context, builder: (_) => const LoxStoreView()),
    );
    return switch (status.phase) {
      LoxPlanPhase.signedOut => (
        glyph: AppGlyphs.account,
        title: l10n.loxSignIn,
        detail: l10n.loxSignInToConnect,
        go: () => show(PageLabel.account),
      ),
      LoxPlanPhase.loading => (
        glyph: AppGlyphs.sync,
        title: l10n.loxPlanLoading,
        detail: null,
        go: null,
      ),
      LoxPlanPhase.failed => (
        glyph: AppGlyphs.warning,
        title: l10n.loxPlanFailed,
        detail: '${status.error} · ${l10n.loxTryAgain}',
        go: refresh,
      ),
      LoxPlanPhase.noPlan => (
        glyph: AppGlyphs.layers,
        title: l10n.loxNoPlan,
        detail: l10n.loxNoPlanTip,
        go: payment ? store : plans,
      ),
      LoxPlanPhase.ended => (
        glyph: AppGlyphs.warning,
        title: l10n.loxRenewPlan,
        detail: status.expiry == null
            ? l10n.loxRenewPlanTip
            : '${status.label} · ${status.expiry!.label}',
        go: plans,
      ),
      LoxPlanPhase.exhausted => (
        glyph: AppGlyphs.warning,
        title: l10n.loxOutOfTraffic,
        detail: '${status.label} · ${l10n.loxTopUpTip}',
        go: plans,
      ),
      LoxPlanPhase.unselected => (
        glyph: AppGlyphs.layers,
        title: l10n.loxUsePlan(status.label),
        detail: l10n.loxUsePlanTip,
        go: () => ref.read(currentProfileIdProvider.notifier).value =
            status.profileId,
      ),
      LoxPlanPhase.active => (
        glyph: AppGlyphs.layers,
        title: status.label,
        detail: [
          _trafficText(context, status.traffic!),
          status.expiry!.label,
          if (status.error != null) l10n.loxPlanStale,
        ].join(' · '),
        go: status.error == null ? plans : refresh,
      ),
    };
  }

  String _trafficText(BuildContext context, LoxTrafficSummary traffic) {
    final l10n = context.appLocalizations;
    return switch (traffic.total) {
      final total? => l10n.loxPlanLeft(
        (total - traffic.used).traffic.show,
        total.traffic.show,
      ),
      null => l10n.loxPlanUsed(traffic.used.traffic.show),
    };
  }
}

VoidCallback? openLoxUpdate(LoxClientUpdate update) => switch (update.url) {
  final url? => () => unawaited(dialogs.openUrl('$url')),
  null => null,
};
