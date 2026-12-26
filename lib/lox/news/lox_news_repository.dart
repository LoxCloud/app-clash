import 'package:fl_clash/lox/lox_api_client.dart';
import 'package:fl_clash/lox/news/lox_news_post.dart';
import 'package:fl_clash/lox/proto_json.dart';
import 'package:fl_clash/lox/rpc_exception.dart';

/// Reads the published announcements.
///
/// An interface rather than one class because a widget test has to answer
/// without a socket: `testWidgets` runs in a fake-async zone where a real
/// request never completes.
abstract interface class LoxNewsRepository {
  /// Every published post, newest first.
  Future<List<LoxNewsPost>> listPosts();

  /// One post's full text, or a `not_found` failure when it is gone.
  Future<LoxNewsPost> getPost(String id);
}

/// [LoxNewsRepository] over the shared API client.
final class LoxHttpNewsRepository implements LoxNewsRepository {
  const LoxHttpNewsRepository({required LoxApiClient client, this.accessToken})
    : _client = client;

  static const _service = 'api.v1.NewsService';

  final LoxApiClient _client;

  /// The token to send when there is one, read fresh per request.
  final String? Function()? accessToken;

  /// `api.v1.NewsService` is behind the backend's `accessOptionalUser` policy,
  /// so `allowRefresh: false` on every call is what keeps a news read from
  /// redeeming the one-shot refresh token, logging anyone out, or queueing
  /// behind a login: a stale token comes back as an anonymous answer instead.
  @override
  Future<List<LoxNewsPost>> listPosts() async {
    final body = await _client.unary(
      _service,
      'ListPosts',
      accessToken: accessToken?.call(),
      allowRefresh: false,
    );
    final posts = [
      for (final item in protoList(body['posts']))
        ?LoxNewsPost.fromJson(protoMessage(item)),
    ];
    return posts..sort(LoxNewsPost.compareNewestFirst);
  }

  @override
  Future<LoxNewsPost> getPost(String id) async {
    final body = await _client.unary(
      _service,
      'GetPost',
      body: {'id': id},
      accessToken: accessToken?.call(),
      allowRefresh: false,
    );
    final post = LoxNewsPost.fromJson(protoMessage(body['post']));
    if (post == null) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.notFound,
        message: 'the announcement is no longer available',
      );
    }
    return post;
  }
}
