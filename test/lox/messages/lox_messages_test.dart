import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';
import '../../helpers/signed_out_lox.dart';

Map<String, Object?> _message(int id, {bool read = false}) => {
  'id': '$id',
  'title': 'Message $id',
  'isRead': read,
  'createdAt': '2026-12-2${id % 10}T00:00:00Z',
};

void main() {
  late FakeLoxApi api;
  late ProviderContainer container;

  setUp(() {
    api = FakeLoxApi({
      'ListUserMessages': () => {
        'messages': [_message(3), _message(2, read: true), _message(1)],
        'total': '3',
      },
    });
    container = ProviderContainer(
      overrides: [
        ...quietLoxClient,
        loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
        loxSessionApiProvider.overrideWithValue(api),
      ],
    );
    container
        .read(loxOrderStateProvider.notifier)
        .seedForTest(const LoxOrderState(unreadMessages: 2));
    container.listen(loxMessagesProvider, (_, _) {});
  });
  tearDown(() => container.dispose());

  LoxMessagesController controller() =>
      container.read(loxMessagesProvider.notifier);
  LoxMessagesState state() => container.read(loxMessagesProvider);
  int unread() => container.read(loxOrderStateProvider).unreadMessages;

  test('reads the messages as the page opens', () async {
    await controller().refresh();

    expect(state().loaded, isTrue);
    expect(state().messages.map((message) => message.id), ['3', '2', '1']);
    expect(state().hasMore, isFalse);
    expect(state().hasUnread, isTrue);
  });

  test('reading one lowers the unread count once', () async {
    await controller().refresh();
    await controller().markRead(state().messages.first);
    await controller().markRead(state().messages.first);

    expect(state().messages.first.isRead, isTrue);
    expect(unread(), 1);
    expect(api.of('MarkMessageRead').single.body, {'id': '3'});
  });

  test('one that could not be marked stays unread', () async {
    await controller().refresh();
    api.answers['MarkMessageRead'] = () => throw loxAnswerLost;
    await controller().markRead(state().messages.first);

    expect(state().messages.first.isRead, isFalse);
    expect(unread(), 2);
  });

  test('marking all as read clears the count', () async {
    await controller().refresh();
    await controller().markAllRead();

    expect(state().hasUnread, isFalse);
    expect(unread(), 0);
  });

  test('deleting an unread one drops it and its count', () async {
    await controller().refresh();
    await controller().delete(state().messages.first);

    expect(state().messages.map((message) => message.id), ['2', '1']);
    expect(state().total, 2);
    expect(unread(), 1);
  });

  test('a refused deletion keeps the message', () async {
    await controller().refresh();
    api.answers['DeleteUserMessage'] = () => throw loxRefused;

    await expectLater(
      controller().delete(state().messages.first),
      throwsA(loxRefused),
    );
    expect(state().messages, hasLength(3));
  });

  test('more messages follow without repeating any', () async {
    api.answers['ListUserMessages'] = () {
      final page = api.of('ListUserMessages').last.body['page'];
      return {
        'messages': page == 1
            ? [for (var id = 25; id > 5; id--) _message(id)]
            : [for (var id = 6; id > 0; id--) _message(id)],
        'total': '25',
      };
    };
    await controller().refresh();
    expect(state().hasMore, isTrue);
    await controller().loadMore();

    expect(state().messages, hasLength(25));
    expect(state().messages.last.id, '1');
    expect(state().hasMore, isFalse);
  });

  test('a failed refresh keeps what was loaded', () async {
    await controller().refresh();
    api.answers['ListUserMessages'] = () => throw loxRefused;
    await controller().refresh();

    expect(state().messages, hasLength(3));
    expect(state().error, 'refused by the server');
  });

  test('a message leads to the panel or to an https address only', () {
    final web = Uri.parse('https://panel.example.test');

    expect(
      '${resolveWebPath(web, '/proxy/order/7')}',
      'https://panel.example.test/proxy/order/7',
    );
    expect(
      '${resolveWebPath(web, 'https://other.test/x')}',
      'https://other.test/x',
    );
    for (final path in ['', '//evil.test/x', 'javascript:alert(1)', 'x']) {
      expect(resolveWebPath(web, path), isNull, reason: path);
    }
  });
}
