import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// The plan in use with the server it goes through, and what stands in the way
/// of connecting. Empty while there is nothing to say.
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
      if (status != null)
        _planRow(context, ref, status, payment: config.allows('payment')),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.listInsets.margin,
        4,
        context.listInsets.margin,
        12,
      ),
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

  _Row _planRow(
    BuildContext context,
    WidgetRef ref,
    LoxPlanStatus status, {
    required bool payment,
  }) {
    final l10n = context.appLocalizations;
    final web = ref.watch(loxWebBaseUrlProvider);
    void show(PageLabel page) =>
        ref.read(currentPageLabelProvider.notifier).toPage(page);
    void plans() => show(PageLabel.plans);
    void refresh() =>
        unawaited(ref.read(loxOrderStateProvider.notifier).refresh());
    VoidCallback buy(LoxWebPage page) => payment
        ? () => unawaited(dialogs.openUrl(page.resolve(web).toString()))
        : plans;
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
        go: buy(LoxWebPage.dashboard),
      ),
      LoxPlanPhase.ended => (
        glyph: AppGlyphs.warning,
        title: l10n.loxRenewPlan,
        detail: status.expiry?.label ?? l10n.loxRenewPlanTip,
        go: buy(LoxWebPage.orders),
      ),
      LoxPlanPhase.exhausted => (
        glyph: AppGlyphs.warning,
        title: l10n.loxOutOfTraffic,
        detail: l10n.loxTopUpTip,
        go: buy(LoxWebPage.dashboard),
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
        title: [?_serverOf(ref), status.label].join(' · '),
        detail: [
          _trafficText(context, status.traffic!),
          status.expiry!.label,
          if (status.error != null) l10n.loxPlanStale,
        ].join(' · '),
        go: status.error == null ? plans : refresh,
      ),
    };
  }

  /// The server the first group sends traffic through.
  String? _serverOf(WidgetRef ref) {
    final group = ref.watch(
      currentGroupsStateProvider.select(
        (state) => state.value.firstOrNull?.name,
      ),
    );
    if (group == null) return null;
    final name = ref.watch(
      realSelectedProxyStateProvider(group).select((state) => state.proxyName),
    );
    return name.isEmpty ? null : name;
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
