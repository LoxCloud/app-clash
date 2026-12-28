import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_billing.dart';
import 'lox_request_stats.dart';
import 'lox_rows.dart';
import 'lox_tickets.dart';

String loxOrderName(LoxOrder order) =>
    order.label.isEmpty ? 'LoxCloud #${order.id}' : order.label;

void showLoxChangeOutcome(LoxChangeOutcome outcome, {required String done}) {
  final l10n = currentAppLocalizations;
  final (text, level) = switch (outcome) {
    LoxChangeOutcome.done => (done, BannerLevel.info),
    LoxChangeOutcome.notSynced => (
      l10n.loxChangeNotSynced,
      BannerLevel.warning,
    ),
    LoxChangeOutcome.unconfirmed => (
      l10n.loxChangeUnconfirmed,
      BannerLevel.warning,
    ),
  };
  dialogs.showBanner(text, level: level);
}

class LoxPlanFigures extends ConsumerWidget {
  const LoxPlanFigures({super.key, required this.order, this.note});

  final LoxOrder order;
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final traffic = LoxTrafficSummary.of(order);
    final expiry = LoxExpirySummary.of(
      order,
      now: ref.watch(loxClockProvider)(),
    );
    final exhausted = traffic.isExhausted;
    final metaStyle = AppTextStyle.footnote.of(context).toLight;
    final warningColor = context.colorScheme.error;
    return Column(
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
        if (note case final note?) ...[
          const SizedBox(height: 4),
          Text(note, style: metaStyle),
        ],
      ],
    );
  }
}

class LoxPlanDetailView extends ConsumerWidget {
  const LoxPlanDetailView({super.key, required this.orderId});

  final String orderId;

  Future<void> _rename(WidgetRef ref, LoxOrder order, String? value) async {
    final name = value?.trim() ?? '';
    if (name.isEmpty || name == loxOrderName(order)) return;
    try {
      final outcome = await ref
          .read(loxOrderActionsProvider)
          .rename(order.id, name);
      showLoxChangeOutcome(
        outcome,
        done: currentAppLocalizations.loxPlanRenamed,
      );
    } on LoxRpcException catch (error) {
      dialogs.showBanner(loxErrorText(error), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final order = ref.watch(
      loxOrderStateProvider.select(
        (state) =>
            state.orders.where((order) => order.id == orderId).firstOrNull,
      ),
    );
    if (order == null) {
      return Scaffold(
        title: l10n.loxPlanDetails,
        body: NullStatus(
          label: l10n.loxPlanGone,
          illustration: NullStatusIllustration.data,
        ),
      );
    }
    final web = ref.watch(loxWebBaseUrlProvider);
    return Scaffold(
      title: loxOrderName(order),
      body: SectionsView(
        children: [
          generateSection(
            items: [
              ListItem(
                title: Text(order.status.label),
                alignment: ListRowAlignment.top,
                subtitle: LoxPlanFigures(order: order),
              ),
              ListItem.input(
                title: Text(l10n.loxPlanName),
                subtitle: Text(loxOrderName(order)),
                dialogTitle: l10n.loxPlanName,
                value: loxOrderName(order),
                maxLength: TextInputLimits.name,
                validator: (value) => (value ?? '').trim().isEmpty
                    ? l10n.emptyTip(l10n.loxPlanName)
                    : null,
                onChanged: (value) => unawaited(_rename(ref, order, value)),
              ),
              ListItem.open(
                title: Text(l10n.loxRequestTrend),
                builder: (_) => LoxRequestStatsView(orderId: orderId),
              ),
              if (ref.watch(loxConfigProvider).allows('ticket'))
                ListItem(
                  title: Text(l10n.loxAskAboutPlan),
                  onTap: () => unawaited(
                    showLoxTicketForm(context, subject: '#$orderId '),
                  ),
                ),
              ListItem(
                title: Text(l10n.loxOpenInPanel),
                trailing: const GlyphIcon(AppGlyphs.openExternal),
                onTap: () => unawaited(
                  dialogs.openUrl('${LoxWebPage.orders.resolve(web, orderId)}'),
                ),
              ),
            ],
          ),
          if (ref.watch(loxConfigProvider).allows('payment'))
            _BillingSection(order: order),
          if (order.isActive) _SubscriptionSection(orderId: orderId),
        ],
      ),
    );
  }
}

class _BillingSection extends ConsumerWidget {
  const _BillingSection({required this.order});

  final LoxOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final now = ref.watch(loxClockProvider)();
    return generateSection(
      items: [
        if (canRenewLoxOrder(order, now: now))
          ListItem.open(
            title: Text(l10n.loxRenew),
            builder: (_) => LoxRenewView(orderId: order.id),
          ),
        if (order.isActive) ...[
          ListItem.open(
            title: Text(l10n.loxRenewEarly),
            subtitle: Text(l10n.loxRenewEarlyHint),
            builder: (_) => LoxRenewView(orderId: order.id, early: true),
          ),
          ListItem.open(
            title: Text(l10n.loxUpgrade),
            subtitle: Text(l10n.loxUpgradeHint),
            builder: (_) => LoxUpgradeView(orderId: order.id),
          ),
        ],
      ],
    );
  }
}

class _SubscriptionSection extends ConsumerStatefulWidget {
  const _SubscriptionSection({required this.orderId});

  final String orderId;

  @override
  ConsumerState<_SubscriptionSection> createState() =>
      _SubscriptionSectionState();
}

class _SubscriptionSectionState extends ConsumerState<_SubscriptionSection> {
  var _busy = false;
  String? _error;

  Future<void> _reset({required bool credentials}) async {
    final l10n = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: credentials ? l10n.loxResetCredentials : l10n.loxResetLink,
      message: TextSpan(
        text: credentials
            ? l10n.loxResetCredentialsConfirm
            : l10n.loxResetLinkConfirm,
      ),
      confirmText: l10n.reset,
      destructive: true,
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final outcome = await ref
          .read(loxOrderActionsProvider)
          .resetSubscription(widget.orderId, resetCredentials: credentials);
      showLoxChangeOutcome(outcome, done: l10n.loxResetDone);
    } on LoxRpcException catch (failure) {
      error = loxErrorText(failure);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return generateSection(
      title: l10n.loxSubscription,
      items: [
        if (_error case final error?) LoxErrorRow(message: error),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.link),
          title: Text(_busy ? l10n.loxWorking : l10n.loxResetLink),
          onTap: _busy ? null : () => unawaited(_reset(credentials: false)),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.key),
          title: Text(l10n.loxResetCredentials),
          onTap: _busy ? null : () => unawaited(_reset(credentials: true)),
        ),
      ],
      footer: l10n.loxResetFooter,
    );
  }
}
