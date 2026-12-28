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

class LoxPlansView extends ConsumerWidget {
  const LoxPlansView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final restoring = ref.watch(loxSessionRestoreProvider).isLoading;
    final loggedIn = ref.watch(loxAccountProvider).loggedIn;
    return Scaffold(
      title: PageLabel.plans.label,
      body: SectionsView(
        children: [
          if (loggedIn)
            ..._plans(context, ref)
          else
            _signIn(context, ref, restoring),
        ],
      ),
    );
  }

  Widget _signIn(BuildContext context, WidgetRef ref, bool restoring) {
    final l10n = context.appLocalizations;
    return generateSection(
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.account),
          title: Text(restoring ? l10n.loxLoadingAccount : l10n.loxSignIn),
          subtitle: restoring ? null : Text(l10n.loxSignInForPlans),
          onTap: restoring
              ? null
              : () => ref
                    .read(currentPageLabelProvider.notifier)
                    .toPage(PageLabel.account),
        ),
      ],
    );
  }

  List<Widget> _plans(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxOrderStateProvider);
    final web = ref.watch(loxWebBaseUrlProvider);
    final now = ref.watch(loxClockProvider)();
    void open(LoxWebPage page) => dialogs.openUrl(page.resolve(web).toString());

    final active = state.activeOrders.toList();
    final inactive = state.inactiveOrders.toList();
    final payment = ref.watch(loxConfigProvider).allows('payment');
    final selectedId = ref.watch(currentProfileIdProvider);
    final profiles = ref.watch(profilesProvider);
    // The user can delete a managed profile, which leaves its entry behind.
    final profileIds = {
      for (final entry in state.managed)
        if (profiles.getProfile(entry.profileId) != null)
          entry.orderId: entry.profileId,
    };
    return [
      generateSection(
        items: [
          if (state.error case final error?) ListItem(title: Text(error)),
          for (final order in active)
            _PlanRow(
              order: order,
              now: now,
              synced: profileIds.containsKey(order.id),
              selected:
                  selectedId != null && profileIds[order.id] == selectedId,
              onTap: switch (profileIds[order.id]) {
                final profileId? =>
                  () => ref.read(currentProfileIdProvider.notifier).value =
                      profileId,
                null => null,
              },
            ),
          if (state.isEmpty && state.synced)
            ListItem(
              title: Text(l10n.loxNoPlan),
              subtitle: Text(l10n.loxNoPlanTip),
              trailing: payment
                  ? const GlyphIcon(AppGlyphs.openExternal)
                  : null,
              onTap: payment ? () => open(LoxWebPage.dashboard) : null,
            ),
          if (state.hasOnlyInactive)
            ListItem(
              title: Text(l10n.loxRenewPlan),
              subtitle: Text(l10n.loxRenewPlanTip),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => open(LoxWebPage.orders),
            ),
          ListItem(
            title: Text(
              state.syncing ? l10n.loxRefreshing : l10n.loxRefreshPlans,
            ),
            onTap: state.syncing
                ? null
                : () => unawaited(
                    ref.read(loxOrderStateProvider.notifier).refresh(),
                  ),
          ),
          if (active.isNotEmpty)
            ListItem(
              title: Text(l10n.loxManageOrders),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => open(LoxWebPage.orders),
            ),
          if (payment)
            ListItem(
              title: Text(l10n.loxBuyPlan),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () => open(LoxWebPage.dashboard),
            ),
        ],
      ),
      if (inactive.isNotEmpty && active.isNotEmpty)
        generateSection(
          title: l10n.loxPastPlans,
          items: [
            for (final order in inactive)
              ListItem(
                title: Text(_nameOf(order)),
                subtitle: Text(order.status.label),
                onTap: () => open(LoxWebPage.orders),
              ),
          ],
        ),
    ];
  }
}

String _nameOf(LoxOrder order) =>
    order.label.isEmpty ? 'LoxCloud #${order.id}' : order.label;

class _PlanRow extends StatelessWidget {
  const _PlanRow({
    required this.order,
    required this.now,
    required this.synced,
    required this.selected,
    required this.onTap,
  });

  final LoxOrder order;
  final DateTime now;

  /// Whether the order has a profile to connect through.
  final bool synced;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final traffic = LoxTrafficSummary.of(order);
    final expiry = LoxExpirySummary.of(order, now: now);
    final exhausted = traffic.isExhausted;
    final metaStyle = AppTextStyle.footnote.of(context).toLight;
    final warningColor = context.colorScheme.error;
    final row = ListItem(
      title: Text(_nameOf(order)),
      alignment: ListRowAlignment.top,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            traffic.label,
            style: exhausted ? metaStyle.copyWith(color: warningColor) : null,
          ),
          if (traffic.isCapped) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              minHeight: 4,
              value: traffic.progress,
              backgroundColor: exhausted
                  ? warningColor.opacity15
                  : context.colorScheme.primary.opacity15,
            ),
          ],
          const SizedBox(height: 4),
          Text(
            exhausted
                ? '${expiry.label} · ${context.appLocalizations.loxOutOfTraffic}'
                : expiry.label,
            style: exhausted
                ? metaStyle.copyWith(color: warningColor)
                : metaStyle,
          ),
          if (!synced) ...[
            const SizedBox(height: 4),
            Text(context.appLocalizations.loxPlanNotSynced, style: metaStyle),
          ],
        ],
      ),
      trailing: selected ? const SelectionCheck() : null,
      onTap: onTap,
    );
    return Semantics(selected: selected, child: row);
  }
}
