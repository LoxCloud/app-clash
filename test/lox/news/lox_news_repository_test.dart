import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/lox_test_server.dart';

/// `api.v1.NewsService` over the shared client.
///
/// Two things matter here beyond the JSON: every call must pass
/// `allowRefresh: false`, because a news read may not redeem the one-shot
/// refresh token or log anyone out, and a failure must come back as an
/// exception a caller can render rather than a crash.
void main() {
  late LoxTestServer server;

  setUp(() async {
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  LoxHttpNewsRepository repository({
    String? token,
    Future<String?> Function()? refresh,
  }) {
    final client = LoxApiClient(baseUrl: server.baseUrl, refresh: refresh);
    addTearDown(client.close);
    return LoxHttpNewsRepository(
      client: client,
      accessToken: token == null ? null : () => token,
    );
  }

  void servePosts(String body) {
    server.on((uri) => uri.path.endsWith('/ListPosts'), (request, _) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(body);
    });
  }

  void servePost(String body) {
    server.on((uri) => uri.path.endsWith('/GetPost'), (request, _) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(body);
    });
  }

  group('ListPosts', () {
    test('posts an empty body to the RPC path', () async {
      servePosts('{"posts":[]}');

      await repository().listPosts();

      final request = server.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/rpc/api.v1.NewsService/ListPosts');
      expect(request.json, isEmpty);
    });

    test('reads the posts and puts the newest first', () async {
      servePosts(
        '{"posts":['
        '{"id":"1","title":"Old","publishedAt":"2026-01-01T00:00:00Z"},'
        '{"id":"3","title":"New","publishedAt":"2026-03-01T00:00:00Z"},'
        '{"id":"2","title":"Middle","publishedAt":"2026-02-01T00:00:00Z"}'
        ']}',
      );

      final posts = await repository().listPosts();

      expect(posts.map((post) => post.title), ['New', 'Middle', 'Old']);
    });

    test('treats a missing posts field as an empty list', () async {
      servePosts('{}');

      expect(await repository().listPosts(), isEmpty);
    });

    test('sends the token when there is one', () async {
      servePosts('{"posts":[]}');

      await repository(token: 'access-1').listPosts();

      expect(server.requests.single.header('authorization'), 'Bearer access-1');
    });

    test('sends no token when nobody is signed in', () async {
      servePosts('{"posts":[]}');

      await repository().listPosts();

      expect(server.requests.single.header('authorization'), isNull);
    });

    test('never refreshes a rejected token', () async {
      // The backend answers `accessOptionalUser` with an anonymous 200, so a
      // 401 here is a server this client cannot read — and redeeming the
      // one-shot refresh token for it would end the user's session.
      server.json({
        'code': 'unauthenticated',
        'message': 'token is expired',
      }, status: 401);
      var refreshes = 0;
      final repo = repository(
        token: 'stale',
        refresh: () async {
          refreshes++;
          return 'fresh';
        },
      );

      await expectLater(
        repo.listPosts(),
        throwsA(
          isA<LoxRpcException>().having(
            (error) => error.connectCode,
            'code',
            LoxConnectCode.unauthenticated,
          ),
        ),
      );
      expect(
        refreshes,
        0,
        reason: 'a news read may not spend the refresh token',
      );
      expect(server.requests, hasLength(1));
    });
  });

  group('GetPost', () {
    test('sends the id as the Proto3 JSON string', () async {
      servePost('{"post":{"id":"42","title":"A","content":"Body"}}');

      await repository().getPost('42');

      final request = server.requests.single;
      expect(request.uri.path, '/api/rpc/api.v1.NewsService/GetPost');
      expect(request.json, {'id': '42'});
    });

    test('returns the post with its body intact', () async {
      servePost(
        '{"post":{"id":"42","title":"A","content":"Line one\\nLine two",'
        '"author":"ops","publishedAt":"2026-01-01T00:00:00Z"}}',
      );

      final post = await repository().getPost('42');

      expect(post.title, 'A');
      expect(post.content, 'Line one\nLine two');
      expect(post.author, 'ops');
    });

    test('never refreshes a rejected token', () async {
      server.json({
        'code': 'unauthenticated',
        'message': 'token is expired',
      }, status: 401);
      var refreshes = 0;
      final repo = repository(
        token: 'stale',
        refresh: () async {
          refreshes++;
          return 'fresh';
        },
      );

      await expectLater(repo.getPost('42'), throwsA(isA<LoxRpcException>()));
      expect(refreshes, 0);
    });

    test('reports a post taken offline as not_found', () async {
      server.json({
        'code': 'not_found',
        'message': 'post not found',
      }, status: 404);

      await expectLater(
        repository().getPost('42'),
        throwsA(
          isA<LoxRpcException>().having(
            (error) => error.connectCode,
            'code',
            LoxConnectCode.notFound,
          ),
        ),
      );
    });

    test('reports a response with no post as not_found', () async {
      servePost('{}');

      await expectLater(
        repository().getPost('42'),
        throwsA(
          isA<LoxRpcException>().having(
            (error) => error.connectCode,
            'code',
            LoxConnectCode.notFound,
          ),
        ),
      );
    });
  });

  group('a server that is not there', () {
    test('surfaces a transport failure rather than hanging', () async {
      final port = await closedPort();
      final client = LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:$port'));
      addTearDown(client.close);

      await expectLater(
        LoxHttpNewsRepository(client: client).listPosts(),
        throwsA(
          isA<LoxRpcException>().having(
            (error) => error.isTransportFailure,
            'isTransportFailure',
            isTrue,
          ),
        ),
      );
    });

    test('surfaces a 5xx as an RPC failure', () async {
      server.json({'code': 'internal', 'message': 'boom'}, status: 500);

      await expectLater(
        repository().listPosts(),
        throwsA(
          isA<LoxRpcException>().having(
            (error) => error.httpStatus,
            'httpStatus',
            500,
          ),
        ),
      );
    });
  });
}
