import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

/// A payment whose answer was lost locks the page: the backend cannot tell a
/// second one from a retry.
mixin _PaymentState<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  var busy = false;
  var locked = false;
  String? error;

  Future<void> pay({
    required String title,
    required String message,
    required String done,
    required Future<LoxChangeOutcome> Function(LoxOrderActions actions) change,
  }) async {
    final confirmed = await dialogs.showMessage(
      title: title,
      message: TextSpan(text: message),
      confirmText: title,
    );
    if (confirmed != true || !mounted || busy || locked) return;
    setState(() {
      busy = true;
      error = null;
    });
    String? failure;
    var unconfirmed = false;
    try {
      switch (await change(ref.read(loxOrderActionsProvider))) {
        case LoxChangeOutcome.unconfirmed:
          unconfirmed = true;
          failure = currentAppLocalizations.loxPaymentUnconfirmed;
        case LoxChangeOutcome.done:
          dialogs.showBanner(done);
          if (mounted) Navigator.of(context).pop();
        case LoxChangeOutcome.notSynced:
          dialogs.showBanner(
            currentAppLocalizations.loxChangeNotSynced,
            level: BannerLevel.warning,
          );
          if (mounted) Navigator.of(context).pop();
      }
    } on LoxRpcException catch (refusal) {
      failure = loxErrorText(refusal);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          locked = unconfirmed;
          error = failure;
        });
      } else if (failure != null) {
        dialogs.showBanner(failure, level: BannerLevel.error);
      }
    }
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.months,
    required this.price,
    required this.selected,
    required this.onTap,
  });

  final int months;
  final double price;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: ListItem(
        title: Text(context.appLocalizations.loxMonths(months)),
        subtitle: Text(loxMoney(price)),
        trailing: selected ? const SelectionCheck() : null,
        onTap: onTap,
      ),
    );
  }
}

/// The balance a payment is taken from, read again on return from the panel.
class _BalanceSection extends ConsumerStatefulWidget {
  const _BalanceSection();

  @override
  ConsumerState<_BalanceSection> createState() => _BalanceSectionState();
}

class _BalanceSectionState extends ConsumerState<_BalanceSection> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(ref.read(loxAuthRepositoryProvider).loadUser()),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final money = ref.watch(loxAccountProvider).user?.money;
    final web = ref.watch(loxWebBaseUrlProvider);
    return generateSection(
      items: [
        ListItem(
          title: Text(l10n.loxBalance),
          subtitle: Text(money == null ? '—' : loxMoney(money)),
        ),
        ListItem(
          title: Text(l10n.loxTopUp),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onTap: () =>
              unawaited(dialogs.openUrl('${LoxWebPage.billing.resolve(web)}')),
        ),
      ],
      footer: l10n.loxTopUpInPanel,
    );
  }
}

class LoxStoreView extends ConsumerWidget {
  const LoxStoreView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxPlanOffersProvider);
    final offers = state.value ?? const <LoxPlanOffer>[];
    return Scaffold(
      title: l10n.loxStore,
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        child: SectionsView(
          children: [
            const _BalanceSection(),
            generateSection(
              title: PageLabel.plans.label,
              items: [
                if (state.error case final LoxRpcException error)
                  LoxErrorRow(
                    message: loxErrorText(error),
                    onRetry: () => ref.invalidate(loxPlanOffersProvider),
                  )
                else if (offers.isEmpty)
                  ListItem(title: Text(l10n.loxNoOffers)),
                for (final offer in offers)
                  ListItem.open(
                    title: Text(offer.name),
                    subtitle: Text(
                      [
                        l10n.loxTrafficPerMonth(offer.trafficGb),
                        l10n.loxPriceFrom(loxMoney(offer.prices.values.first)),
                      ].join(' · '),
                    ),
                    builder: (_) => LoxOfferView(offer: offer),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class LoxOfferView extends ConsumerStatefulWidget {
  const LoxOfferView({super.key, required this.offer});

  final LoxPlanOffer offer;

  @override
  ConsumerState<LoxOfferView> createState() => _LoxOfferViewState();
}

class _LoxOfferViewState extends ConsumerState<LoxOfferView>
    with _PaymentState {
  late var _months = widget.offer.prices.keys.first;

  Future<void> _buy() {
    final l10n = context.appLocalizations;
    final offer = widget.offer;
    final months = _months;
    return pay(
      title: l10n.loxBuy,
      message: l10n.loxBuyConfirm(
        offer.name,
        l10n.loxMonths(months),
        loxMoney(offer.prices[months]!),
      ),
      done: l10n.loxBought,
      change: (actions) => actions.buy(offer.id, months: months),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final offer = widget.offer;
    return Scaffold(
      title: offer.name,
      body: SectionsView(
        children: [
          generateSection(
            items: [
              ListItem(
                title: Text(l10n.loxTrafficPerMonth(offer.trafficGb)),
                subtitle: offer.info.isEmpty ? null : Text(offer.info),
              ),
            ],
          ),
          generateSection(
            title: l10n.loxPeriod,
            items: [
              for (final MapEntry(key: months, value: price)
                  in offer.prices.entries)
                _PeriodRow(
                  months: months,
                  price: price,
                  selected: months == _months,
                  onTap: busy ? null : () => setState(() => _months = months),
                ),
            ],
            footer: l10n.loxDiscountTip,
          ),
          const _BalanceSection(),
          _PaySection(
            label: l10n.loxBuy,
            busy: busy,
            error: error,
            onPay: locked ? null : _buy,
          ),
        ],
      ),
    );
  }
}

class _PaySection extends StatelessWidget {
  const _PaySection({
    required this.label,
    required this.busy,
    required this.error,
    required this.onPay,
  });

  final String label;
  final bool busy;
  final String? error;

  final Future<void> Function()? onPay;

  @override
  Widget build(BuildContext context) {
    final onPay = this.onPay;
    return generateSection(
      items: [
        if (error case final error?) LoxErrorRow(message: error),
        if (onPay != null)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.checkCircle),
            title: Text(busy ? context.appLocalizations.loxWorking : label),
            onTap: busy ? null : () => unawaited(onPay()),
          ),
      ],
    );
  }
}

/// Adds time to a plan. An [early] renewal also starts its traffic over.
class LoxRenewView extends ConsumerStatefulWidget {
  const LoxRenewView({super.key, required this.orderId, this.early = false});

  final String orderId;
  final bool early;

  @override
  ConsumerState<LoxRenewView> createState() => _LoxRenewViewState();
}

class _LoxRenewViewState extends ConsumerState<LoxRenewView>
    with _PaymentState {
  int? _picked;

  Future<void> _renew(int months, LoxRenewalQuote quote) {
    final l10n = context.appLocalizations;
    final price = loxMoney(quote.price);
    return pay(
      title: widget.early ? l10n.loxRenewEarly : l10n.loxRenew,
      message: widget.early
          ? l10n.loxRenewEarlyConfirm(price, quote.earlyDays)
          : l10n.loxRenewConfirm(price, l10n.loxMonths(months)),
      done: l10n.loxRenewed,
      change: (actions) =>
          actions.renew(widget.orderId, months: months, early: widget.early),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final provider = loxRenewalQuotesProvider(widget.orderId);
    final state = ref.watch(provider);
    final quotes = {
      for (final MapEntry(key: months, value: quote)
          in (state.value ?? const <int, LoxRenewalQuote>{}).entries)
        if (!widget.early || months == 1) months: quote,
    };
    final months = _picked ?? quotes.keys.firstOrNull;
    final quote = quotes[months];
    final title = widget.early ? l10n.loxRenewEarly : l10n.loxRenew;
    return Scaffold(
      title: title,
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        child: SectionsView(
          children: [
            generateSection(
              title: l10n.loxPeriod,
              items: [
                if (state.error case final LoxRpcException error)
                  LoxErrorRow(
                    message: loxErrorText(error),
                    onRetry: () => ref.invalidate(provider),
                  )
                else if (quotes.isEmpty)
                  ListItem(title: Text(l10n.loxNoOffers)),
                for (final entry in quotes.entries)
                  _PeriodRow(
                    months: entry.key,
                    price: entry.value.price,
                    selected: entry.key == months,
                    onTap: busy
                        ? null
                        : () => setState(() => _picked = entry.key),
                  ),
              ],
              footer: widget.early && quote != null
                  ? l10n.loxRenewEarlyTip(quote.earlyDays)
                  : null,
            ),
            const _BalanceSection(),
            if (months != null && quote != null)
              _PaySection(
                label: title,
                busy: busy,
                error: error,
                onPay: locked ? null : () => _renew(months, quote),
              ),
          ],
        ),
      ),
    );
  }
}

/// Moves a plan to a larger one, paid for with half the time it has left.
class LoxUpgradeView extends ConsumerStatefulWidget {
  const LoxUpgradeView({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<LoxUpgradeView> createState() => _LoxUpgradeViewState();
}

class _LoxUpgradeViewState extends ConsumerState<LoxUpgradeView> {
  LoxUpgradePreview? _preview;
  var _busy = false;

  /// The answer to an upgrade was lost. Sending its token again is safe, and is
  /// the only way to learn what became of it.
  var _uncertain = false;
  String? _error;

  Future<void> _run(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await change();
    } on LoxRpcException catch (failure) {
      error = loxErrorText(failure);
      if (!failure.neverSent) {
        _preview = null;
        _uncertain = false;
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error ?? _error;
        });
      }
    }
  }

  Future<void> _pick(LoxPlanOffer target) => _run(() async {
    _preview = await ref
        .read(loxOrderActionsProvider)
        .previewUpgrade(widget.orderId, target.id);
  });

  Future<void> _upgrade(LoxUpgradePreview preview) async {
    final l10n = context.appLocalizations;
    if (!_uncertain) {
      final confirmed = await dialogs.showMessage(
        title: l10n.loxUpgrade,
        message: TextSpan(text: l10n.loxUpgradeConfirm(preview.target.name)),
        confirmText: l10n.loxUpgrade,
        destructive: true,
      );
      if (confirmed != true || !mounted) return;
    }
    await _run(() async {
      final outcome = await ref
          .read(loxOrderActionsProvider)
          .upgrade(widget.orderId, preview.token);
      if (outcome == LoxChangeOutcome.unconfirmed) {
        _uncertain = true;
        _error = l10n.loxUpgradeUnconfirmed;
        return;
      }
      showLoxUpgradeDone(outcome);
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final provider = loxUpgradeOptionsProvider(widget.orderId);
    final state = ref.watch(provider);
    final options = state.value;
    final preview = _preview;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        title: l10n.loxUpgrade,
        body: NullStatusSwitcher(
          isLoading: state.isLoading && !state.hasValue,
          child: SectionsView(
            children: [
              generateSection(
                items: [
                  if (_error case final error?) LoxErrorRow(message: error),
                  if (state.error case final LoxRpcException error)
                    LoxErrorRow(
                      message: loxErrorText(error),
                      onRetry: () => ref.invalidate(provider),
                    ),
                  if (preview == null) ...[
                    if (options != null && options.plans.isEmpty)
                      ListItem(
                        title: Text(
                          options.reason.isEmpty
                              ? l10n.loxNoOffers
                              : options.reason,
                        ),
                      ),
                    for (final plan in options?.plans ?? const <LoxPlanOffer>[])
                      ListItem(
                        title: Text(plan.name),
                        subtitle: Text(l10n.loxTrafficPerMonth(plan.trafficGb)),
                        trailing: const GlyphIcon(AppGlyphs.chevronForward),
                        onTap: _busy ? null : () => unawaited(_pick(plan)),
                      ),
                  ] else
                    ..._previewRows(context, preview),
                ],
                footer: l10n.loxUpgradeTip,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _previewRows(BuildContext context, LoxUpgradePreview preview) {
    final l10n = context.appLocalizations;
    return [
      ListItem(
        title: Text(preview.target.name),
        subtitle: Text(l10n.loxTrafficPerMonth(preview.target.trafficGb)),
      ),
      ListItem(
        title: Text(l10n.loxExpiryNow),
        subtitle: Text(preview.oldExpiry?.showFull ?? '—'),
      ),
      ListItem(
        title: Text(l10n.loxExpiryAfter),
        subtitle: Text(preview.newExpiry?.showFull ?? '—'),
      ),
      ListItem(
        leading: const GlyphIcon(AppGlyphs.arrowUp),
        title: Text(
          _busy
              ? l10n.loxWorking
              : _uncertain
              ? l10n.loxUpgradeCheck
              : l10n.loxUpgrade,
        ),
        onTap: _busy ? null : () => unawaited(_upgrade(preview)),
      ),
      if (!_uncertain)
        ListItem(
          title: Text(l10n.loxChooseAnother),
          onTap: _busy ? null : () => setState(() => _preview = null),
        ),
    ];
  }
}

void showLoxUpgradeDone(LoxChangeOutcome outcome) {
  final l10n = currentAppLocalizations;
  final synced = outcome == LoxChangeOutcome.done;
  dialogs.showBanner(
    synced ? l10n.loxUpgraded : l10n.loxChangeNotSynced,
    level: synced ? BannerLevel.info : BannerLevel.warning,
  );
}
