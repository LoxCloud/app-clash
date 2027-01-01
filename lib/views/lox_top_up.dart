import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

const _presets = [20, 50, 100, 200];

const _checkInterval = Duration(seconds: 10);

class LoxTopUpView extends StatefulWidget {
  const LoxTopUpView({super.key});

  @override
  State<LoxTopUpView> createState() => _LoxTopUpViewState();
}

class _LoxTopUpViewState extends State<LoxTopUpView> {
  LoxPayment? _payment;

  @override
  Widget build(BuildContext context) {
    return switch (_payment) {
      final payment? => _PaymentPage(
        payment: payment,
        onAgain: () => setState(() => _payment = null),
      ),
      null => _AmountPage(
        onStarted: (payment) => setState(() => _payment = payment),
      ),
    };
  }
}

class _AmountPage extends ConsumerStatefulWidget {
  const _AmountPage({required this.onStarted});

  final ValueChanged<LoxPayment> onStarted;

  @override
  ConsumerState<_AmountPage> createState() => _AmountPageState();
}

class _AmountPageState extends ConsumerState<_AmountPage> {
  final _amount = TextEditingController(text: '${_presets.first}');
  LoxPayMethod? _picked;
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _start(LoxPayMethod method) async {
    if (_busy) return;
    final l10n = context.appLocalizations;
    final amount = parseLoxTopUp(_amount.text);
    if (amount == null) {
      setState(
        () => _error = l10n.loxTopUpRange('¥$loxMinTopUp', '¥$loxMaxTopUp'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? failure;
    try {
      final payment = await ref
          .read(loxTopUpActionsProvider)
          .start(method, amount);
      if (mounted) widget.onStarted(payment);
    } on LoxRpcException catch (error) {
      failure = error.isOutcomeUnknown
          ? l10n.loxTopUpUnconfirmed
          : loxErrorText(error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failure;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxPayMethodsProvider);
    final methods = state.value ?? const <LoxPayMethod>[];
    final method = _picked ?? methods.firstOrNull;
    final money = ref.watch(loxAccountProvider).user?.money;
    final web = ref.watch(loxWebBaseUrlProvider);
    return Scaffold(
      title: l10n.loxTopUp,
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        child: SectionsView(
          children: [
            generateSection(
              items: [
                ListItem(
                  title: Text(l10n.loxBalance),
                  subtitle: Text(money == null ? '—' : loxMoney(money)),
                ),
              ],
            ),
            generateSection(
              title: l10n.loxPayMethod,
              items: [
                if (state.error case final LoxRpcException error)
                  LoxErrorRow(
                    message: loxErrorText(error),
                    onRetry: () => ref.invalidate(loxPayMethodsProvider),
                  )
                else if (methods.isEmpty)
                  ListItem(title: Text(l10n.loxNoOffers)),
                for (final item in methods)
                  LoxChoiceRow(
                    title: item.name,
                    selected: item == method,
                    onTap: _busy ? null : () => setState(() => _picked = item),
                  ),
              ],
            ),
            if (method != null) ...[
              _amountSection(l10n),
              LoxPaySection(
                label: l10n.loxContinueToPay,
                busy: _busy,
                error: _error,
                onPay: () => _start(method),
              ),
            ],
            generateSection(
              items: [
                ListItem.open(
                  title: Text(l10n.loxTopUpHistory),
                  builder: (_) => const LoxChargesView(),
                ),
                ListItem(
                  title: Text(l10n.loxTopUpOnWeb),
                  trailing: const GlyphIcon(AppGlyphs.openExternal),
                  onTap: () => unawaited(
                    dialogs.openUrl('${LoxWebPage.billing.resolve(web)}'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _amountSection(AppLocalizations l10n) {
    return generateSection(
      items: [
        FormRow(
          title: l10n.loxAmount,
          trailing: FormRowTextField(
            controller: _amount,
            hintText: '¥',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
        DecorationListItem(
          title: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in _presets)
                  Chip(
                    label: '¥$preset',
                    selected: parseLoxTopUp(_amount.text) == preset,
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _amount.text = '$preset';
                            _error = null;
                          }),
                  ),
              ],
            ),
          ),
        ),
      ],
      footer: l10n.loxTopUpAmountTip,
    );
  }
}

class _PaymentPage extends ConsumerStatefulWidget {
  const _PaymentPage({required this.payment, required this.onAgain});

  final LoxPayment payment;
  final VoidCallback onAgain;

  @override
  ConsumerState<_PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends ConsumerState<_PaymentPage> {
  late final Timer _timer;
  late final AppLifecycleListener _lifecycle;
  var _status = LoxChargeStatus.pending;
  var _checking = false;
  var _asked = false;
  String? _error;

  bool get _waiting =>
      _status == LoxChargeStatus.pending || _status == LoxChargeStatus.unknown;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_checkInterval, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        return;
      }
      unawaited(_check());
    });
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  /// Only a check the user [asked] for says that it failed.
  Future<void> _check({bool asked = false}) async {
    if (_checking || !_waiting) return;
    _checking = true;
    setState(() => _asked = asked);
    LoxChargeStatus? status;
    String? failure;
    try {
      status = await ref.read(loxTopUpActionsProvider).check(widget.payment);
    } on LoxRpcException catch (error) {
      failure = asked ? loxErrorText(error) : _error;
    } finally {
      _checking = false;
      if (mounted) {
        setState(() {
          _asked = false;
          _error = failure;
          _status = status ?? _status;
        });
        if (!_waiting) _timer.cancel();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final LoxPayment(:amount, :url, :qrCode) = widget.payment;
    return Scaffold(
      title: l10n.loxTopUp,
      body: SectionsView(
        children: [
          generateSection(
            items: [
              if (_error case final error?) LoxErrorRow(message: error),
              ListItem(
                leading: _status == LoxChargeStatus.paid
                    ? GlyphIcon(
                        AppGlyphs.checkCircle,
                        color: context.colorScheme.primary,
                      )
                    : null,
                title: Text(loxMoney(amount)),
                subtitle: Text(_statusText(l10n, _status)),
              ),
            ],
            footer: _waiting ? l10n.loxTopUpWaitTip : null,
          ),
          if (_waiting && qrCode.isNotEmpty)
            generateSection(
              items: [
                DecorationListItem(
                  title: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: QrCodeView(data: qrCode)),
                  ),
                ),
              ],
              footer: l10n.loxScanToPay,
            ),
          generateSection(
            items: [
              if (_waiting) ...[
                if (url != null)
                  ListItem(
                    title: Text(l10n.loxOpenPayPage),
                    trailing: const GlyphIcon(AppGlyphs.openExternal),
                    onTap: () => unawaited(dialogs.openUrl('$url')),
                  ),
                ListItem(
                  title: Text(_asked ? l10n.loxWorking : l10n.loxUpgradeCheck),
                  onTap: _asked ? null : () => unawaited(_check(asked: true)),
                ),
              ] else
                ListItem(
                  title: Text(l10n.done),
                  onTap: () => Navigator.of(context).pop(),
                ),
              ListItem(title: Text(l10n.loxTopUpAgain), onTap: widget.onAgain),
            ],
          ),
        ],
      ),
    );
  }
}

String _statusText(AppLocalizations l10n, LoxChargeStatus status) =>
    switch (status) {
      LoxChargeStatus.pending => l10n.loxTopUpWaiting,
      LoxChargeStatus.paid => l10n.loxTopUpPaid,
      LoxChargeStatus.failed => l10n.loxTopUpFailed,
      LoxChargeStatus.refunded => l10n.loxTopUpRefunded,
      LoxChargeStatus.unknown => l10n.loxStatusUnknown,
    };

class LoxChargesView extends ConsumerWidget {
  const LoxChargesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxChargesProvider);
    final charges = state.value ?? const <LoxCharge>[];
    final names = {
      for (final method
          in ref.watch(loxPayMethodsProvider).value ?? const <LoxPayMethod>[])
        method.id: method.name,
    };
    return Scaffold(
      title: l10n.loxTopUpHistory,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: l10n.loxNewsRefresh,
          isLoading: state.isRefreshing,
          onPressed: state.isLoading
              ? null
              : () => ref.invalidate(loxChargesProvider),
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        isEmpty: charges.isEmpty && !state.hasError,
        nullStatus: NullStatus(
          label: l10n.loxNoTopUps,
          illustration: NullStatusIllustration.data,
        ),
        child: CustomScrollView(
          slivers: [
            SliverSections(
              bottom: 16,
              slivers: [
                if (state.error case final LoxRpcException error)
                  SliverToBoxAdapter(
                    child: generateSection(
                      items: [
                        LoxErrorRow(
                          message: loxErrorText(error),
                          onRetry: () => ref.invalidate(loxChargesProvider),
                        ),
                      ],
                    ),
                  ),
                generateSliverSection(
                  items: charges,
                  itemBuilder: (charge) => ListItem(
                    key: ValueKey(charge.id),
                    title: Text(loxMoney(charge.money)),
                    subtitle: Text(
                      [
                        _statusText(l10n, charge.status),
                        ?names[charge.methodId],
                        ?charge.createdAt?.showFull,
                      ].join(' · '),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
