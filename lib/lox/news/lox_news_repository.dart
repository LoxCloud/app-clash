import 'package:fl_clash/lox/lox_api_client.dart';
import 'package:fl_clash/lox/news/lox_news_post.dart';
import 'package:fl_clash/lox/proto_json.dart';
import 'package:fl_clash/lox/rpc_exception.dart';

abstract interface class LoxNewsRepository {
  Future<List<LoxNewsPost>> listPosts();

  Future<LoxNewsPost> getPost(String id);
}

final class LoxHttpNewsRepository implements LoxNewsRepository {
  const LoxHttpNewsRepository({required LoxApiClient client, this.accessToken})
    : _client = client;

  static const _service = 'api.v1.NewsService';

  final LoxApiClient _client;

  final String? Function()? accessToken;

  @override
  Future<List<LoxNewsPost>> listPosts() async {
    final body = await _client.unary(
      _service,
      'ListPosts',
      accessToken: accessToken?.call(),
      // Anonymous reads are allowed, so one never spends the refresh token.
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
