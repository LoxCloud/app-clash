import 'dart:async';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The announcements section of the account page.
///
/// It sits above the login form on purpose: `NewsService` is behind the
/// backend's `accessOptionalUser` policy, so a maintenance notice or a pricing
/// change has to reach someone who cannot sign in at all. Nothing here can block
/// the sections below it — a failure is a row of its own with a retry.
class LoxNewsView extends ConsumerWidget {
  const LoxNewsView({super.key});

  /// How many posts the panel lists before the rest are dropped.
  ///
  /// A handful is what someone reads on an account page, and the web panel
  /// keeps the same count for the same reason.
  static const maxVisible = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(loxNewsStateProvider);
    final controller = ref.read(loxNewsStateProvider.notifier);
    return generateSection(
      title: 'Announcements',
      items: [
        for (final post in state.posts.take(maxVisible))
          _LoxNewsRow(post: post),
        if (state.error case final error?) _LoxNewsErrorRow(message: error),
        if (state.isEmpty) const _LoxNewsEmptyRow(),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.sync),
          title: Text(state.loading ? 'Loading announcements…' : 'Refresh'),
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
      title: Text(post.title.isEmpty ? 'Announcement' : post.title),
      subtitle: Text(newsDateText(post.displayTime)),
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
    return const ListItem(
      leading: GlyphIcon(AppGlyphs.info),
      title: Text('No announcements yet'),
    );
  }
}

/// One announcement's full text, over a fresh `GetPost`.
///
/// The list copy is on screen from the first frame so a tap has an answer even
/// before the request lands, and the body always comes from `GetPost` so the
/// server's visibility rules apply to the content too. A post taken offline
/// between the list and the tap therefore keeps the list's copy beside the
/// reason, rather than text that reads as current.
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

  /// Bumped per request so an answer that arrives after a newer one cannot
  /// overwrite the page.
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
    final post = _post ?? widget.post;
    final error = _error;
    final content = post.content.trim();
    return Scaffold(
      title: post.title.isEmpty ? 'Announcement' : post.title,
      body: SectionsView(
        children: [
          generateSection(
            items: [
              if (_loading)
                const ListItem(
                  leading: GlyphIcon(AppGlyphs.sync),
                  title: Text('Loading the announcement…'),
                  trailing: ActivityIndicator(size: 24),
                ),
              if (error != null) ...[
                ListItem(
                  leading: GlyphIcon(
                    AppGlyphs.warning,
                    color: context.colorScheme.error,
                  ),
                  title: Text(error),
                ),
                ListItem(
                  title: const Text('Try again'),
                  onTap: () => unawaited(_load()),
                ),
              ],
              if (post.author.isNotEmpty)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.info),
                  title: const Text('Author'),
                  subtitle: Text(post.author),
                ),
              if (post.displayTime case final time?)
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.clock),
                  title: const Text('Published'),
                  subtitle: Text(newsDateText(time)),
                ),
            ],
          ),
          generateSection(
            title: 'Details',
            items: [
              ListItem(
                alignment: ListRowAlignment.top,
                title: SelectableText(
                  content.isEmpty ? 'This announcement has no text.' : content,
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

/// A post's date as `YYYY-MM-DD` in the reader's own time zone.
String newsDateText(DateTime? value) {
  if (value == null) return 'No date';
  final local = value.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}
