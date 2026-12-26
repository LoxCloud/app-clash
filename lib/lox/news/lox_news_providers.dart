import 'dart:async';

import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/news/lox_news_post.dart';
import 'package:fl_clash/lox/news/lox_news_repository.dart';
import 'package:fl_clash/lox/redact.dart';
import 'package:fl_clash/lox/rpc_exception.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the account page's announcement panel shows.
final class LoxNewsState {
  const LoxNewsState({
    this.posts = const [],
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  /// The state before the first load: the panel is about to ask.
  const LoxNewsState.loading() : this(loading: true);

  final List<LoxNewsPost> posts;

  final bool loading;

  /// A request has finished at least once, so an empty [posts] is an answer
  /// rather than the state before the first load.
  final bool loaded;

  /// A message safe to show, or null. Never carries a URL or a token.
  final String? error;

  bool get isEmpty => loaded && posts.isEmpty && error == null;

  LoxNewsState copyWith({
    List<LoxNewsPost>? posts,
    bool? loading,
    bool? loaded,
    String? error,
    bool clearError = false,
  }) {
    return LoxNewsState(
      posts: posts ?? this.posts,
      loading: loading ?? this.loading,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// A provider rather than a direct construction so a widget test can answer
/// without a socket.
final loxNewsRepositoryProvider = Provider<LoxNewsRepository>((ref) {
  return LoxHttpNewsRepository(
    client: ref.watch(loxApiClientProvider),
    accessToken: () => ref.read(loxAuthRepositoryProvider).session?.accessToken,
  );
});

/// Loads the announcements, and reloads when the API client changes.
///
/// It never throws: a news fetch that failed may not break the page it sits on,
/// so every failure lands in [LoxNewsState.error] and the login, order and
/// connection sections stay usable.
///
/// Not `final`: a widget test seeds a state that never loads, because a real
/// request cannot complete inside `testWidgets`' fake-async zone. The repository
/// rules themselves are covered by plain `test()` files.
class LoxNewsController extends Notifier<LoxNewsState> {
  Future<void>? _inFlight;

  @override
  LoxNewsState build() {
    // Watched, not read: the API address is editable at runtime, and a panel
    // left on the old server's answer would be wrong. A request still in flight
    // belongs to the old client, so it is dropped rather than shared.
    ref.watch(loxNewsRepositoryProvider);
    _inFlight = null;
    unawaited(Future.microtask(() => ref.mounted ? refresh() : null));
    return const LoxNewsState.loading();
  }

  /// Reloads the list, sharing one request with any caller already waiting.
  Future<void> refresh() {
    if (_inFlight case final inFlight?) return inFlight;
    late final Future<void> request;
    request = _load().whenComplete(() {
      if (identical(_inFlight, request)) _inFlight = null;
    });
    return _inFlight = request;
  }

  Future<void> _load() async {
    if (!ref.mounted) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final posts = await ref.read(loxNewsRepositoryProvider).listPosts();
      if (!ref.mounted) return;
      state = LoxNewsState(posts: posts, loaded: true);
    } on LoxRpcException catch (error) {
      if (!ref.mounted) return;
      // The posts already on screen stay: a failed refresh says nothing about
      // the announcements that did load.
      state = state.copyWith(
        loading: false,
        loaded: true,
        error: newsErrorMessage(error),
      );
    }
  }
}

final loxNewsStateProvider = NotifierProvider<LoxNewsController, LoxNewsState>(
  LoxNewsController.new,
);

/// The message an announcement failure shows.
///
/// A transport failure gets a sentence of its own, because the backend's text
/// for one is written for a developer. Everything else is redacted first, since
/// a message may echo the URI it was given.
String newsErrorMessage(LoxRpcException error) {
  if (error.isTransportFailure) {
    return 'Could not reach LoxCloud. Check your connection.';
  }
  if (error.connectCode == LoxConnectCode.notFound) {
    return 'This announcement is no longer available.';
  }
  final message = redactLoxSecrets(error.message).trim();
  return message.isEmpty ? 'The announcements could not be loaded.' : message;
}
