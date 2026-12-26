import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LoxNewsView extends ConsumerWidget {
  const LoxNewsView({super.key});

  static const maxVisible = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxNewsStateProvider);
    final controller = ref.read(loxNewsStateProvider.notifier);
    return generateSection(
      title: l10n.loxAnnouncements,
      items: [
        for (final post in state.posts.take(maxVisible))
          _LoxNewsRow(post: post),
        if (state.error case final error?) _LoxNewsErrorRow(message: error),
        if (state.isEmpty) const _LoxNewsEmptyRow(),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.sync),
          title: Text(
            state.loading ? l10n.loxNewsLoading : l10n.loxNewsRefresh,
          ),
          trailing: state.loading ? const ActivityIndicator(size: 24) : null,
          onTap: state.loading ? null : () => unawaited(controller.refresh()),
        ),
      ],
    );
  }
}

class _LoxNewsRow extends StatelessWidget {
  const _LoxNewsRow({required this.post});

  final LoxNewsPost post;

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      title: Text(_titleOf(context, post)),
      subtitle: Text(_dateText(context, post.displayTime)),
      builder: (_) => LoxNewsDetailView(post: post),
    );
  }
}

class _LoxNewsErrorRow extends StatelessWidget {
  const _LoxNewsErrorRow({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return ListItem(
      leading: GlyphIcon(AppGlyphs.warning, color: context.colorScheme.error),
      title: Text(message),
    );
  }
}

class _LoxNewsEmptyRow extends StatelessWidget {
  const _LoxNewsEmptyRow();

  @override
  Widget build(BuildContext context) {
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.info),
      title: Text(context.appLocalizations.loxNewsEmpty),
    );
  }
}

class LoxNewsDetailView extends ConsumerStatefulWidget {
  const LoxNewsDetailView({super.key, required this.post});

  final LoxNewsPost post;

  @override
  ConsumerState<LoxNewsDetailView> createState() => _LoxNewsDetailViewState();
}

class _LoxNewsDetailViewState extends ConsumerState<LoxNewsDetailView> {
  LoxNewsPost? _post;
  var _loading = false;
  String? _error;

  var _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final post = await ref
          .read(loxNewsRepositoryProvider)
          .getPost(widget.post.id);
      if (!mounted || request != _request) return;
      setState(() {
        _post = post;
        _loading = false;
      });
    } on LoxRpcException catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _error = newsErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final post = _post ?? widget.post;
    final error = _error;
    final content = post.content.trim();
    return Scaffold(
      title: _titleOf(context, post),
      body: SectionsView(
        children: [
          generateSection(
            items: [
              if (_loading)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.sync),
                  title: Text(l10n.loxNewsLoadingPost),
                  trailing: const ActivityIndicator(size: 24),
                ),
              if (error != null) ...[
                _LoxNewsErrorRow(message: error),
                ListItem(
                  title: Text(l10n.retry),
                  onTap: () => unawaited(_load()),
                ),
              ],
              if (post.author.isNotEmpty)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.info),
                  title: Text(l10n.loxNewsAuthor),
                  subtitle: Text(post.author),
                ),
              if (post.displayTime case final time?)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.clock),
                  title: Text(l10n.loxNewsPublished),
                  subtitle: Text(_dateText(context, time)),
                ),
            ],
          ),
          generateSection(
            title: l10n.loxNewsDetails,
            items: [
              ListItem(
                alignment: ListRowAlignment.top,
                title: SelectableText(
                  content.isEmpty ? l10n.loxNewsNoText : content,
                  style: AppTextStyle.body.of(context).copyWith(height: 1.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _titleOf(BuildContext context, LoxNewsPost post) =>
    post.title.isEmpty ? context.appLocalizations.loxAnnouncement : post.title;

String _dateText(BuildContext context, DateTime? value) {
  if (value == null) return context.appLocalizations.loxNewsNoDate;
  final local = value.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}
