import 'dart:async';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/lox_providers.dart';
import 'package:fl_clash/lox/news/lox_news_post.dart';
import 'package:fl_clash/lox/news/lox_news_repository.dart';
import 'package:fl_clash/lox/redact.dart';
import 'package:fl_clash/lox/rpc_exception.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class LoxNewsState {
  const LoxNewsState({
    this.posts = const [],
    this.loading = false,
    this.loaded = false,
    this.error,
  });

  const LoxNewsState.loading() : this(loading: true);

  final List<LoxNewsPost> posts;

  final bool loading;

  /// Whether a request has finished, so an empty [posts] is an answer.
  final bool loaded;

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

final loxNewsRepositoryProvider = Provider<LoxNewsRepository>((ref) {
  return LoxHttpNewsRepository(
    client: ref.watch(loxApiClientProvider),
    accessToken: () => ref.read(loxAuthRepositoryProvider).session?.accessToken,
  );
});

class LoxNewsController extends Notifier<LoxNewsState> {
  Future<void>? _inFlight;

  @override
  LoxNewsState build() {
    ref.watch(loxNewsRepositoryProvider);
    _inFlight = null;
    unawaited(Future.microtask(() => ref.mounted ? refresh() : null));
    return const LoxNewsState.loading();
  }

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
    final repository = ref.read(loxNewsRepositoryProvider);
    // An API address edit rebuilds the repository under a request in flight.
    bool isCurrent() =>
        ref.mounted &&
        identical(repository, ref.read(loxNewsRepositoryProvider));
    state = state.copyWith(loading: true, clearError: true);
    try {
      final posts = await repository.listPosts();
      if (!isCurrent()) return;
      state = LoxNewsState(posts: posts, loaded: true);
    } on LoxRpcException catch (error) {
      if (!isCurrent()) return;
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

String newsErrorMessage(LoxRpcException error) {
  final l10n = currentAppLocalizations;
  if (error.isTransportFailure) {
    return l10n.loxNewsUnreachable;
  }
  if (error.connectCode == LoxConnectCode.notFound) {
    return l10n.loxNewsGone;
  }
  final message = redactLoxSecrets(error.message).trim();
  return message.isEmpty ? l10n.loxNewsLoadFailed : message;
}
