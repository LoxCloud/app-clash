import 'dart:async';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeNews implements LoxNewsRepository {
  _FakeNews({this.posts = const [], this.listError});

  List<LoxNewsPost> posts;
  LoxRpcException? listError;

  var listCalls = 0;
  var getCalls = 0;

  /// Completed by the test, so a request can be held open.
  Completer<void>? gate;

  @override
  Future<List<LoxNewsPost>> listPosts() async {
    listCalls++;
    if (gate case final gate?) await gate.future;
    if (listError case final error?) throw error;
    return posts;
  }

  @override
  Future<LoxNewsPost> getPost(String id) async {
    getCalls++;
    if (gate case final gate?) await gate.future;
    return posts.firstWhere((post) => post.id == id);
  }
}

LoxNewsPost post(String id, {String title = 'A', String? time}) => LoxNewsPost(
  id: id,
  title: title,
  content: 'Body $id',
  publishedAt: time == null ? null : DateTime.parse(time),
);

void main() {
  ProviderContainer containerWith(_FakeNews repository) {
    final container = ProviderContainer(
      overrides: [loxNewsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('loads once on first read', () async {
    final repository = _FakeNews(posts: [post('1')]);
    final container = containerWith(repository);

    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await pumpEventQueue();

    expect(repository.listCalls, 1);
    final state = container.read(loxNewsStateProvider);
    expect(state.posts.map((post) => post.id), ['1']);
    expect(state.loaded, isTrue);
    expect(state.loading, isFalse);
    expect(state.error, isNull);
  });

  test('shows loading while the request is in flight', () async {
    final repository = _FakeNews(posts: [post('1')])..gate = Completer<void>();
    final container = containerWith(repository);
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await pumpEventQueue();

    expect(container.read(loxNewsStateProvider).loading, isTrue);
    expect(container.read(loxNewsStateProvider).loaded, isFalse);

    repository.gate!.complete();
    await pumpEventQueue();

    expect(container.read(loxNewsStateProvider).loading, isFalse);
  });

  test('a failure is a message, never a thrown error', () async {
    final repository = _FakeNews(
      listError: const LoxRpcException(
        connectCode: LoxConnectCode.unavailable,
        message: 'could not reach the server',
        isTransportFailure: true,
      ),
    );
    final container = containerWith(repository);
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await pumpEventQueue();

    final state = container.read(loxNewsStateProvider);
    expect(state.error, 'Could not reach LoxCloud. Check your connection.');
    expect(state.loaded, isTrue, reason: 'the panel stops loading');
    expect(state.loading, isFalse);
    expect(state.posts, isEmpty);
  });

  test('a failed refresh keeps the posts already on screen', () async {
    final repository = _FakeNews(posts: [post('1')]);
    final container = containerWith(repository);
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await pumpEventQueue();
    expect(container.read(loxNewsStateProvider).posts, hasLength(1));

    repository.listError = const LoxRpcException(
      connectCode: LoxConnectCode.internal,
      message: 'boom',
      httpStatus: 500,
    );
    await container.read(loxNewsStateProvider.notifier).refresh();

    final state = container.read(loxNewsStateProvider);
    expect(state.posts, hasLength(1), reason: 'the list that loaded stays');
    expect(state.error, 'boom');
    expect(state.loading, isFalse);
  });

  test('a second refresh while one runs shares the first request', () async {
    final repository = _FakeNews(posts: [post('1')])..gate = Completer<void>();
    final container = containerWith(repository);
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await pumpEventQueue();
    expect(repository.listCalls, 1);

    final controller = container.read(loxNewsStateProvider.notifier);
    final first = controller.refresh();
    final second = controller.refresh();

    repository.gate!.complete();
    await Future.wait([first, second]);

    expect(repository.listCalls, 1, reason: 'the answers would be identical');
  });

  test('an empty answer is the empty state, not an error', () async {
    final container = containerWith(_FakeNews());
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    await pumpEventQueue();

    final state = container.read(loxNewsStateProvider);
    expect(state.isEmpty, isTrue);
    expect(state.error, isNull);
  });

  test('a reload after a base-URL change reads the new repository', () async {
    final second = _FakeNews(posts: [post('2')]);
    final container = ProviderContainer(
      overrides: [
        loxNewsRepositoryProvider.overrideWith(
          (ref) => ref.watch(_swappableRepositoryProvider),
        ),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(
      loxNewsStateProvider,
      (_, _) {},
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await pumpEventQueue();
    expect(container.read(loxNewsStateProvider).posts.single.id, '1');

    container.read(_swappableRepositoryProvider.notifier).swap(second);
    await pumpEventQueue();

    expect(
      container.read(loxNewsStateProvider).posts.single.id,
      '2',
      reason: 'a panel left on the old server answer would be wrong',
    );
  });

  test(
    'an answer or a failure from before a base-URL change is dropped',
    () async {
      const failure = LoxRpcException(
        connectCode: LoxConnectCode.unavailable,
        message: 'closed',
        isTransportFailure: true,
      );
      for (final error in [null, failure]) {
        final slow = _FakeNews(posts: [post('1')], listError: error)
          ..gate = Completer<void>();
        final container = ProviderContainer(
          overrides: [
            loxNewsRepositoryProvider.overrideWith(
              (ref) => ref.watch(_swappableRepositoryProvider),
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(_swappableRepositoryProvider.notifier).swap(slow);
        final subscription = container.listen(loxNewsStateProvider, (_, _) {});
        addTearDown(subscription.close);
        await pumpEventQueue();
        expect(slow.listCalls, 1);

        container
            .read(_swappableRepositoryProvider.notifier)
            .swap(_FakeNews(posts: [post('2')]));
        await pumpEventQueue();
        slow.gate!.complete();
        await pumpEventQueue();

        final state = container.read(loxNewsStateProvider);
        expect(state.posts.single.id, '2');
        expect(state.error, isNull);
      }
    },
  );
}

/// A repository the test can replace, standing in for the provider a base-URL
/// edit rebuilds.
final _swappableRepositoryProvider =
    NotifierProvider<_SwappableRepository, LoxNewsRepository>(
      _SwappableRepository.new,
    );

final class _SwappableRepository extends Notifier<LoxNewsRepository> {
  @override
  LoxNewsRepository build() => _FakeNews(posts: [post('1')]);

  void swap(LoxNewsRepository repository) => state = repository;
}
