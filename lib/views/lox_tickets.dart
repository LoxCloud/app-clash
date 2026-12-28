import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

String _sendErrorText(LoxRpcException error) => error.isOutcomeUnknown
    ? currentAppLocalizations.loxSendUnconfirmed
    : loxErrorText(error);

Future<void> showLoxTicketForm(
  BuildContext context, {
  String subject = '',
  bool withDiagnostics = false,
}) {
  return showFormSheet<void>(
    context: context,
    builder: (_) =>
        LoxTicketForm(subject: subject, withDiagnostics: withDiagnostics),
  );
}

class LoxTicketsView extends ConsumerWidget {
  const LoxTicketsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxTicketsProvider);
    final tickets = state.value ?? const <LoxTicket>[];
    void refresh() => ref.invalidate(loxTicketsProvider);
    return Scaffold(
      title: l10n.loxSupportTickets,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.add,
          tooltip: l10n.loxNewTicket,
          onPressed: () => unawaited(showLoxTicketForm(context)),
        ),
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: l10n.loxNewsRefresh,
          isLoading: state.isRefreshing,
          onPressed: state.isLoading ? null : refresh,
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        isEmpty: state.hasValue && !state.hasError && tickets.isEmpty,
        nullStatus: NullStatus(
          label: l10n.loxNoTickets,
          description: l10n.loxNoTicketsTip,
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
                          onRetry: refresh,
                        ),
                      ],
                    ),
                  ),
                generateSliverSection(
                  items: tickets,
                  itemBuilder: (ticket) => ListItem.open(
                    key: ValueKey(ticket.id),
                    title: Text(
                      ticket.subject,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        ticket.status.label,
                        ?ticket.lastActivity?.show,
                      ].join(' · '),
                    ),
                    builder: (_) => LoxTicketView(id: ticket.id),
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

class LoxTicketView extends ConsumerStatefulWidget {
  const LoxTicketView({super.key, required this.id});

  final String id;

  @override
  ConsumerState<LoxTicketView> createState() => _LoxTicketViewState();
}

class _LoxTicketViewState extends ConsumerState<LoxTicketView> {
  final _reply = TextEditingController();
  var _busy = false;
  String? _error;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function(LoxTicketActions actions) change,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await change(ref.read(loxTicketActionsProvider));
    } on LoxRpcException catch (failure) {
      error = _sendErrorText(failure);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _send() async {
    final content = _reply.text.trim();
    if (content.isEmpty) return;
    await _run((actions) => actions.reply(widget.id, content));
    if (mounted && _error == null) _reply.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxTicketProvider(widget.id));
    final ticket = state.value;
    return Scaffold(
      title: ticket?.subject ?? l10n.loxSupportTickets,
      body: NullStatusSwitcher(
        isLoading: state.isLoading && !state.hasValue,
        child: SectionsView(
          children: [
            if (state.error case final LoxRpcException error)
              generateSection(
                items: [
                  LoxErrorRow(
                    message: loxErrorText(error),
                    onRetry: () => ref.invalidate(loxTicketProvider(widget.id)),
                  ),
                ],
              ),
            if (ticket != null) ...[
              for (final post in ticket.posts) _PostSection(post: post),
              _replySection(context, ticket),
            ],
          ],
        ),
      ),
    );
  }

  Widget _replySection(BuildContext context, LoxTicket ticket) {
    final l10n = context.appLocalizations;
    return generateSection(
      title: ticket.status.label,
      items: [
        if (_error case final error?) LoxErrorRow(message: error),
        if (!ticket.isClosed) ...[
          ListItem(
            title: TextField(
              controller: _reply,
              enabled: !_busy,
              minLines: 2,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(hintText: l10n.loxReplyHint),
            ),
          ),
          ListItem(
            leading: const GlyphIcon(AppGlyphs.send),
            title: Text(_busy ? l10n.loxWorking : l10n.send),
            onTap: _busy ? null : () => unawaited(_send()),
          ),
        ],
        ListItem(
          leading: GlyphIcon(
            ticket.isClosed ? AppGlyphs.undo : AppGlyphs.checkCircle,
          ),
          title: Text(
            ticket.isClosed ? l10n.loxReopenTicket : l10n.loxCloseTicket,
          ),
          onTap: _busy
              ? null
              : () => unawaited(
                  _run(
                    (actions) =>
                        actions.setClosed(ticket.id, closed: !ticket.isClosed),
                  ),
                ),
        ),
      ],
    );
  }
}

class _PostSection extends StatelessWidget {
  const _PostSection({required this.post});

  final LoxTicketPost post;

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return generateSection(
      title: post.fromUser ? l10n.loxTicketYou : l10n.loxTicketSupport,
      items: [
        ListItem(
          title: SelectableText(
            post.content,
            style: AppTextStyle.body.of(context).copyWith(height: 1.5),
          ),
        ),
        for (final file in post.files)
          ListItem(
            title: Text(
              file.pathSegments.lastOrNull ?? file.host,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const GlyphIcon(AppGlyphs.openExternal),
            onTap: () => unawaited(dialogs.openUrl('$file')),
          ),
      ],
      footer: post.createdAt?.showFull,
    );
  }
}

class LoxTicketForm extends ConsumerStatefulWidget {
  const LoxTicketForm({
    super.key,
    this.subject = '',
    this.withDiagnostics = false,
  });

  final String subject;
  final bool withDiagnostics;

  @override
  ConsumerState<LoxTicketForm> createState() => _LoxTicketFormState();
}

class _LoxTicketFormState extends ConsumerState<LoxTicketForm> {
  late final _subject = TextEditingController(text: widget.subject);
  final _description = TextEditingController();
  late var _attach = widget.withDiagnostics;
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _subject.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.appLocalizations;
    final subject = _subject.text.trim();
    final description = _description.text.trim();
    final report = _attach
        ? ref.read(loxDiagnosticsProvider).value?.report
        : null;
    final missing = subject.isEmpty
        ? l10n.loxTicketSubject
        : description.isEmpty
        ? l10n.loxTicketDescription
        : null;
    if (missing != null) {
      setState(() => _error = l10n.emptyTip(missing));
      return;
    }
    if (_attach && report == null) {
      setState(() => _error = l10n.loxDiagnosticsRunning);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(loxTicketActionsProvider)
          .create(
            subject: subject,
            description: [description, ?report].join('\n\n---\n'),
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      dialogs.showBanner(l10n.loxTicketSent);
    } on LoxRpcException catch (error) {
      if (mounted) setState(() => _error = _sendErrorText(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return FormPage(
      title: l10n.loxNewTicket,
      saveLabel: l10n.submit,
      onSave: () => unawaited(_submit()),
      saving: _saving,
      error: _error,
      children: [
        generateSection(
          items: [
            FormRow(
              title: l10n.loxTicketSubject,
              trailing: FormRowTextField(
                controller: _subject,
                hintText: l10n.required,
                textInputAction: TextInputAction.next,
                inputFormatters: TextInputLimits.limit(TextInputLimits.name),
              ),
            ),
            DecorationListItem(
              title: TextField(
                controller: _description,
                minLines: 4,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: l10n.loxTicketDescription,
                ),
              ),
            ),
          ],
        ),
        generateSection(
          items: [
            ListItem.toggle(
              title: Text(l10n.loxAttachDiagnostics),
              value: _attach,
              onChanged: (value) => setState(() => _attach = value),
            ),
            if (_attach) const _ReportPreview(),
          ],
          footer: l10n.loxAttachDiagnosticsTip,
          last: true,
        ),
      ],
    );
  }
}

class _ReportPreview extends ConsumerWidget {
  const _ReportPreview();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(loxDiagnosticsProvider).value?.report;
    return ListItem(
      title: Text(
        report ?? context.appLocalizations.loxDiagnosticsRunning,
        style: AppTextStyle.footnote.of(context),
      ),
    );
  }
}
