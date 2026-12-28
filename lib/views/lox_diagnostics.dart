import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_tickets.dart';

class LoxDiagnosticsView extends ConsumerWidget {
  const LoxDiagnosticsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxDiagnosticsProvider);
    final diagnostics = state.value;
    final canAsk =
        ref.watch(loxAccountProvider).loggedIn &&
        ref.watch(loxConfigProvider).allows('ticket');
    return Scaffold(
      title: l10n.loxDiagnostics,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: l10n.loxRunAgain,
          isLoading: state.isRefreshing,
          onPressed: state.isLoading
              ? null
              : () => ref.invalidate(loxDiagnosticsProvider),
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: diagnostics == null,
        child: SectionsView(
          children: [
            if (diagnostics != null) ...[
              generateSection(
                items: [
                  for (final entry in diagnostics.entries)
                    _CheckRow(entry: entry),
                ],
              ),
              generateSection(
                title: l10n.loxReport,
                items: [
                  ListItem(
                    title: SelectableText(
                      diagnostics.report,
                      style: AppTextStyle.footnote.of(context),
                    ),
                  ),
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.copy),
                    title: Text(l10n.copy),
                    onTap: () => unawaited(dialogs.copy(diagnostics.report)),
                  ),
                  if (canAsk)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.compose),
                      title: Text(l10n.loxNewTicket),
                      onTap: () => unawaited(
                        showLoxTicketForm(context, withDiagnostics: true),
                      ),
                    ),
                ],
                footer: l10n.loxReportTip,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.entry});

  final LoxCheckEntry entry;

  static String _titleOf(AppLocalizations l10n, LoxCheck check) =>
      switch (check) {
        LoxCheck.service => l10n.loxCheckService,
        LoxCheck.core => l10n.loxCheckCore,
        LoxCheck.plan => l10n.loxCheckPlan,
        LoxCheck.connection => l10n.loxCheckConnection,
      };

  static String _adviceOf(AppLocalizations l10n, LoxCheck check) =>
      switch (check) {
        LoxCheck.service => l10n.loxAdviceService,
        LoxCheck.core => l10n.loxAdviceCore,
        LoxCheck.plan => l10n.loxAdvicePlan,
        LoxCheck.connection => l10n.loxAdviceConnection,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final (:check, :result, :note) = entry;
    final colorScheme = context.colorScheme;
    return ListItem(
      leading: switch (result) {
        LoxCheckResult.passed => GlyphIcon(
          AppGlyphs.checkCircle,
          color: colorScheme.primary,
        ),
        LoxCheckResult.failed => GlyphIcon(
          AppGlyphs.warning,
          color: colorScheme.error,
        ),
        LoxCheckResult.skipped => const GlyphIcon(AppGlyphs.info),
      },
      title: Text(_titleOf(l10n, check)),
      subtitle: Text(switch (result) {
        LoxCheckResult.passed when note.endsWith(' ms') =>
          '${l10n.loxCheckPassed} · $note',
        LoxCheckResult.passed => l10n.loxCheckPassed,
        LoxCheckResult.failed => _adviceOf(l10n, check),
        LoxCheckResult.skipped => l10n.loxCheckSkipped,
      }),
    );
  }
}
