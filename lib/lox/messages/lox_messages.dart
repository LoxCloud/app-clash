import 'dart:async';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class LoxMessage {
  const LoxMessage({
    required this.id,
    this.title = '',
    this.content = '',
    this.path = '',
    this.isRead = false,
    this.createdAt,
  });

  final String id;
  final String title;
  final String content;

  /// The panel page the message is about; see [resolveWebPath].
  final String path;
  final bool isRead;
  final DateTime? createdAt;

  LoxMessage asRead() => LoxMessage(
    id: id,
    title: title,
    content: content,
    path: path,
    isRead: true,
    createdAt: createdAt,
  );

  static LoxMessage? fromJson(Map<String, Object?> json) {
    final id = protoInt64(json['id']);
    if (id == null) return null;
    return LoxMessage(
      id: '$id',
      title: (protoString(json['title']) ?? '').trim(),
      content: (protoString(json['content']) ?? '').trim(),
      path: protoString(json['path']) ?? '',
      isRead: protoBool(json['isRead']) ?? false,
      createdAt: protoTimestamp(json['createdAt']),
    );
  }
}

final class LoxMessagesState {
  const LoxMessagesState({
    this.messages = const [],
    this.total = 0,
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  final List<LoxMessage> messages;

  final int total;
  final bool loading;

  /// Whether a request has succeeded, so an empty [messages] is an answer.
  final bool loaded;
  final String? error;

  bool get hasMore => messages.length < total;

  bool get hasUnread => messages.any((message) => !message.isRead);
}

class LoxMessagesController extends Notifier<LoxMessagesState> {
  static const pageSize = 20;
  static const _service = 'UserMessageService';

  @override
  LoxMessagesState build() {
    ref.watch(loxAuthRepositoryProvider);
    unawaited(Future.microtask(() => ref.mounted ? refresh() : null));
    return const LoxMessagesState(loading: true);
  }

  LoxSessionApi get _api => ref.read(loxSessionApiProvider);

  Future<void> refresh() => _load(page: 1, kept: const []);

  /// A deletion shifts what a page holds, so the page the list ends in is read
  /// again rather than skipped.
  Future<void> loadMore() =>
      _load(page: state.messages.length ~/ pageSize + 1, kept: state.messages);

  Future<void> _load({
    required int page,
    required List<LoxMessage> kept,
  }) async {
    final before = state;
    state = LoxMessagesState(
      messages: before.messages,
      total: before.total,
      loaded: before.loaded,
      loading: true,
    );
    try {
      final body = await _api.call(_service, 'ListUserMessages', {
        'page': page,
        'pageSize': pageSize,
      });
      if (!ref.mounted) return;
      final known = {for (final message in kept) message.id};
      state = LoxMessagesState(
        messages: [
          ...kept,
          for (final item in protoList(body['messages']))
            if (LoxMessage.fromJson(protoMessage(item)) case final message?
                when !known.contains(message.id))
              message,
        ],
        total: protoInt64(body['total']) ?? 0,
        loaded: true,
      );
    } on LoxRpcException catch (error) {
      if (!ref.mounted) return;
      state = LoxMessagesState(
        messages: before.messages,
        total: before.total,
        loaded: before.loaded,
        error: loxErrorText(error),
      );
    }
  }

  /// Best effort: a message that could not be marked stays unread.
  Future<void> markRead(LoxMessage message) async {
    if (message.isRead) return;
    try {
      await _api.call(_service, 'MarkMessageRead', {'id': message.id});
    } on LoxRpcException {
      return;
    }
    if (!ref.mounted) return;
    _replace([
      for (final held in state.messages)
        held.id == message.id ? held.asRead() : held,
    ]);
    _countUnread(-1);
  }

  Future<void> markAllRead() async {
    await _api.call(_service, 'MarkAllMessagesRead');
    if (!ref.mounted) return;
    _replace([for (final held in state.messages) held.asRead()]);
    ref.read(loxOrderStateProvider.notifier).setUnreadMessages(0);
  }

  Future<void> delete(LoxMessage message) async {
    await _api.call(_service, 'DeleteUserMessage', {'id': message.id});
    if (!ref.mounted) return;
    final held = state.messages.where((held) => held.id == message.id);
    if (held.isEmpty) return;
    if (!held.first.isRead) _countUnread(-1);
    _replace([
      for (final held in state.messages)
        if (held.id != message.id) held,
    ], total: state.total - 1);
  }

  void _replace(List<LoxMessage> messages, {int? total}) {
    state = LoxMessagesState(
      messages: messages,
      total: total ?? state.total,
      loading: state.loading,
      loaded: state.loaded,
      error: state.error,
    );
  }

  void _countUnread(int change) {
    final orders = ref.read(loxOrderStateProvider);
    ref
        .read(loxOrderStateProvider.notifier)
        .setUnreadMessages(orders.unreadMessages + change);
  }
}

final loxMessagesProvider =
    NotifierProvider.autoDispose<LoxMessagesController, LoxMessagesState>(
      LoxMessagesController.new,
    );
