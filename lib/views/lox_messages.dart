import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

/// Notices about the account: orders, payments and what support wrote.
class LoxMessagesView extends ConsumerWidget {
  const LoxMessagesView({super.key});

  Future<void> _markAllRead(WidgetRef ref) async {
    try {
      await ref.read(loxMessagesProvider.notifier).markAllRead();
    } on LoxRpcException catch (error) {
      dialogs.showBanner(loxErrorText(error), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxMessagesProvider);
    final controller = ref.read(loxMessagesProvider.notifier);
    final error = state.error;
    return Scaffold(
      title: l10n.loxMessages,
      iconActions: [
        if (state.hasUnread)
          IconButtonData(
            glyph: AppGlyphs.checkDouble,
            tooltip: l10n.loxMarkAllRead,
            onPressed: () => unawaited(_markAllRead(ref)),
          ),
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: l10n.loxNewsRefresh,
          isLoading: state.loading && state.loaded,
          onPressed: state.loading
              ? null
              : () => unawaited(controller.refresh()),
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: state.loading && !state.loaded,
        isEmpty: state.loaded && state.messages.isEmpty && error == null,
        nullStatus: NullStatus(
          label: l10n.loxNoMessages,
          illustration: NullStatusIllustration.data,
        ),
        child: CustomScrollView(
          slivers: [
            SliverSections(
              bottom: 16,
              slivers: [
                if (error != null)
                  SliverToBoxAdapter(
                    child: generateSection(
                      items: [
                        LoxErrorRow(
                          message: error,
                          onRetry: () => unawaited(controller.refresh()),
                        ),
                      ],
                    ),
                  ),
                generateSliverSection(
                  items: state.messages,
                  itemBuilder: (message) =>
                      _MessageRow(key: ValueKey(message.id), message: message),
                ),
                if (state.hasMore)
                  SliverToBoxAdapter(
                    child: generateSection(
                      items: [
                        ListItem(
                          title: Text(
                            state.loading ? l10n.loading : l10n.loxLoadMore,
                          ),
                          onTap: state.loading
                              ? null
                              : () => unawaited(controller.loadMore()),
                        ),
                      ],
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

String _titleOf(BuildContext context, LoxMessage message) =>
    message.title.isEmpty ? context.appLocalizations.loxMessage : message.title;

class _MessageRow extends StatelessWidget {
  const _MessageRow({super.key, required this.message});

  final LoxMessage message;

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      title: Text(
        _titleOf(context, message),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (!message.isRead) context.appLocalizations.loxUnread,
          ?message.createdAt?.show,
        ].join(' · '),
        style: message.isRead
            ? null
            : TextStyle(color: context.colorScheme.primary),
      ),
      builder: (_) => LoxMessageDetailView(message: message),
    );
  }
}

class LoxMessageDetailView extends ConsumerStatefulWidget {
  const LoxMessageDetailView({super.key, required this.message});

  final LoxMessage message;

  @override
  ConsumerState<LoxMessageDetailView> createState() =>
      _LoxMessageDetailViewState();
}

class _LoxMessageDetailViewState extends ConsumerState<LoxMessageDetailView> {
  var _deleting = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      Future.microtask(() async {
        if (!mounted) return;
        await ref.read(loxMessagesProvider.notifier).markRead(widget.message);
      }),
    );
  }

  Future<void> _delete() async {
    final l10n = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l10n.loxDeleteMessage,
      message: TextSpan(text: l10n.loxDeleteMessageTip),
      confirmText: l10n.delete,
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await ref.read(loxMessagesProvider.notifier).delete(widget.message);
      if (mounted) Navigator.of(context).pop();
    } on LoxRpcException catch (error) {
      dialogs.showBanner(loxErrorText(error), level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final message = widget.message;
    final link = resolveWebPath(ref.watch(loxWebBaseUrlProvider), message.path);
    // Held here, so the list this came from keeps its pages while it is covered.
    ref.watch(loxMessagesProvider.select((state) => state.loading));
    return Scaffold(
      title: _titleOf(context, message),
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.delete,
          tooltip: l10n.delete,
          isLoading: _deleting,
          onPressed: _deleting ? null : () => unawaited(_delete()),
        ),
      ],
      body: SectionsView(
        children: [
          generateSection(
            items: [
              ListItem(
                title: SelectableText(
                  message.content.isEmpty
                      ? l10n.loxMessageNoText
                      : message.content,
                  style: AppTextStyle.body.of(context).copyWith(height: 1.5),
                ),
              ),
            ],
            footer: message.createdAt?.showFull,
          ),
          if (link != null)
            generateSection(
              items: [
                ListItem(
                  title: Text(l10n.loxOpenInPanel),
                  trailing: const GlyphIcon(AppGlyphs.openExternal),
                  onTap: () => unawaited(dialogs.openUrl('$link')),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
