import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_account.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/signed_out_lox.dart';
import '../helpers/test_app.dart';

/// A repository that answers from memory.
///
/// The panel is drawn inside `testWidgets`' fake-async zone, where a socket
/// never answers, so the HTTP paths are covered by `test/lox/news/` as plain
/// `test()` and this fake is what the widget tests read through.
final class _FakeNews implements LoxNewsRepository {
  _FakeNews({this.posts = const [], this.listError, this.postError});

  List<LoxNewsPost> posts;
  LoxRpcException? listError;
  LoxRpcException? postError;

  var listCalls = 0;
  var getCalls = 0;

  /// Completed by the test, so a request can be held open.
  Completer<void>? gate;

  @override
  Future<List<LoxNewsPost>> listPosts() async {
    listCalls++;
    if (gate case final gate?) await gate.future;
    if (listError case final error?) throw error;
    // The real repository sorts; the fake keeps that contract so the panel's
    // own limit is what a test measures.
    return [...posts]..sort(LoxNewsPost.compareNewestFirst);
  }

  @override
  Future<LoxNewsPost> getPost(String id) async {
    getCalls++;
    if (gate case final gate?) await gate.future;
    if (postError case final error?) throw error;
    return posts.firstWhere((post) => post.id == id);
  }
}

LoxNewsPost newsPost(
  String id, {
  String title = 'A title',
  String content = 'A body',
  String? published,
}) => LoxNewsPost(
  id: id,
  title: title,
  content: content,
  publishedAt: published == null ? null : DateTime.parse(published),
);

Future<ProviderContainer> pumpNews(
  WidgetTester tester,
  LoxNewsRepository repository,
) async {
  final container = ProviderContainer(
    overrides: [
      ...quietLoxClient,
      loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
      loxNewsRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const TestApp(child: LoxAccountView()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return container;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
  });

  testWidgets('shows the announcements above the sign-in form', (tester) async {
    await pumpNews(
      tester,
      _FakeNews(
        posts: [
          newsPost('2', title: 'Newer', published: '2026-02-01T00:00:00Z'),
          newsPost('1', title: 'Older', published: '2026-01-01T00:00:00Z'),
        ],
      ),
    );

    expect(find.text('Announcements'), findsOneWidget);
    expect(find.text('Newer'), findsOneWidget);
    expect(find.text('Older'), findsOneWidget);
    expect(
      find.text('Email'),
      findsOneWidget,
      reason: 'the panel is visible before anyone signs in',
    );
    expect(
      tester.getTopLeft(find.text('Announcements')).dy,
      lessThan(tester.getTopLeft(find.text('Email')).dy),
      reason: 'a maintenance notice has to reach someone who cannot sign in',
    );
  });

  testWidgets('dates a post by its published date', (tester) async {
    await pumpNews(
      tester,
      _FakeNews(posts: [newsPost('1', published: '2026-02-03T00:00:00Z')]),
    );

    final local = DateTime.utc(2026, 2, 3).toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    expect(find.text('${local.year}-$month-$day'), findsOneWidget);
  });

  testWidgets('lists no more than five posts', (tester) async {
    await pumpNews(
      tester,
      _FakeNews(
        posts: [
          for (var i = 1; i <= 8; i++)
            newsPost(
              '$i',
              title: 'Post $i',
              published: '2026-01-0${i}T00:00:00Z',
            ),
        ],
      ),
    );

    expect(find.text('Post 8'), findsOneWidget);
    expect(
      find.text('Post 4'),
      findsOneWidget,
      reason: 'the fifth of the eight, in newest-first order',
    );
    expect(find.text('Post 3'), findsNothing);
  });

  testWidgets('shows the empty state when nothing is published', (
    tester,
  ) async {
    await pumpNews(tester, _FakeNews());

    expect(find.text('No announcements yet'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
  });

  testWidgets('a failure is a row, and the sign-in form still works', (
    tester,
  ) async {
    await pumpNews(
      tester,
      _FakeNews(
        listError: const LoxRpcException(
          connectCode: LoxConnectCode.unavailable,
          message: 'could not reach the server',
          isTransportFailure: true,
        ),
      ),
    );

    expect(
      find.text('Could not reach LoxCloud. Check your connection.'),
      findsOneWidget,
    );
    expect(
      find.text('Email'),
      findsOneWidget,
      reason: 'a failed news read may not take the login form with it',
    );
    expect(find.text('Password'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the retry row asks again', (tester) async {
    final repository = _FakeNews(
      listError: const LoxRpcException(
        connectCode: LoxConnectCode.internal,
        message: 'boom',
        httpStatus: 500,
      ),
    );
    await pumpNews(tester, repository);
    expect(repository.listCalls, 1);

    repository
      ..listError = null
      ..posts = [newsPost('1', title: 'Back')];
    await tester.tap(find.text('Refresh'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repository.listCalls, 2);
    expect(find.text('Back'), findsOneWidget);
    expect(find.text('boom'), findsNothing);
  });

  testWidgets('opening a post shows its body with the newlines kept', (
    tester,
  ) async {
    final repository = _FakeNews(
      posts: [
        newsPost(
          '1',
          title: 'Maintenance',
          content: 'Line one\nLine two\n\nLine four',
          published: '2026-01-01T00:00:00Z',
        ),
      ],
    );
    await pumpNews(tester, repository);

    await tester.tap(find.text('Maintenance'));
    await tester.pumpAndSettle();

    expect(repository.getCalls, 1);
    expect(find.text('Line one\nLine two\n\nLine four'), findsOneWidget);
    expect(find.text('Maintenance'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a post taken offline keeps the list copy and offers a retry', (
    tester,
  ) async {
    final repository = _FakeNews(
      posts: [newsPost('1', title: 'Gone soon', content: 'The list copy')],
      postError: const LoxRpcException(
        connectCode: LoxConnectCode.notFound,
        message: 'post not found',
      ),
    );
    await pumpNews(tester, repository);

    await tester.tap(find.text('Gone soon'));
    await tester.pumpAndSettle();

    expect(find.text('This announcement is no longer available.'), findsOne);
    expect(
      find.text('The list copy'),
      findsOneWidget,
      reason: 'the copy the list carried is better than an empty page',
    );

    repository.postError = null;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repository.getCalls, 2);
    expect(
      find.text('This announcement is no longer available.'),
      findsNothing,
    );
  });

  testWidgets('a detail answer that lands after the reader left is dropped', (
    tester,
  ) async {
    final repository = _FakeNews(
      posts: [newsPost('1', title: 'First', content: 'First body')],
    )..gate = Completer<void>();
    await pumpNews(tester, repository);
    repository.gate!.complete();
    await tester.pumpAndSettle();

    // A held-open detail request, and the reader leaves before it answers.
    repository.gate = Completer<void>();
    await tester.tap(find.text('First'));
    await tester.pump();
    expect(repository.getCalls, 1);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.text('First body'), findsNothing);

    repository.gate!.complete();
    await tester.pumpAndSettle();

    expect(
      tester.takeException(),
      isNull,
      reason: 'a late answer for a page that is gone must not setState on it',
    );
    expect(find.text('Announcements'), findsOneWidget);
  });
}
