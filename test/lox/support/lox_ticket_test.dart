import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';
import '../../helpers/signed_out_lox.dart';

final _ticket = {
  'id': 'T1',
  'userId': '9',
  'subject': 'Slow',
  'description': 'It is slow.',
  'status': 'TICKET_STATUS_REPLIED',
  'createdAt': '1000',
  'files': [
    {'url': 'https://files.example.test/a.png'},
    {'url': 'http://files.example.test/b.png'},
    null,
  ],
  'replies': [
    {'userId': '2', 'content': 'Try another node.', 'createdAt': '5000'},
    {'userId': '9', 'content': 'Better.', 'createdAt': '6000'},
  ],
};

void main() {
  test('tells the user and support apart', () {
    final ticket = LoxTicket.fromJson(_ticket)!;

    expect(ticket.posts.map((post) => post.fromUser), [true, false, true]);
    expect(ticket.posts.first.content, 'It is slow.');
    expect(ticket.status, LoxTicketStatus.replied);
    expect(
      ticket.lastActivity,
      DateTime.fromMillisecondsSinceEpoch(6000 * 1000, isUtc: true),
    );
  });

  test('links only to files over https', () {
    final files = LoxTicket.fromJson(_ticket)!.posts.first.files;

    expect(files.map((file) => file.path), ['/a.png']);
  });

  group('changes', () {
    late FakeLoxApi api;
    late ProviderContainer container;

    setUp(() {
      api = FakeLoxApi({
        'GetTicket': () => {'ticket': _ticket},
        'ListTickets': () => {
          'tickets': [
            {'id': 'old', 'createdAt': '10'},
            _ticket,
            {'id': 'mid', 'createdAt': '3000'},
          ],
        },
      });
      container = ProviderContainer(
        overrides: [
          ...quietLoxClient,
          loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
          loxSessionApiProvider.overrideWithValue(api),
        ],
      );
    });
    tearDown(() => container.dispose());

    LoxTicketActions actions() => container.read(loxTicketActionsProvider);

    test('the ticket with the latest answer comes first', () async {
      container.listen(loxTicketsProvider, (_, _) {});
      final tickets = await container.read(loxTicketsProvider.future);

      expect(tickets.map((ticket) => ticket.id), ['T1', 'mid', 'old']);
    });

    test('a ticket and a reply are each sent once', () async {
      await actions().create(subject: 's', description: 'd');
      await actions().reply('T1', 'thanks');

      expect(api.calls.every((call) => call.once), isTrue);
      expect(api.of('ReplyTicket').single.body, {
        'ticketId': 'T1',
        'content': 'thanks',
      });
    });

    test('a change reads the ticket again, even when it failed', () async {
      container.listen(loxTicketProvider('T1'), (_, _) {});
      await container.read(loxTicketProvider('T1').future);
      api.answers['ReplyTicket'] = () => throw loxAnswerLost;

      await expectLater(
        actions().reply('T1', 'thanks'),
        throwsA(loxAnswerLost),
      );
      await container.read(loxTicketProvider('T1').future);

      expect(api.of('GetTicket'), hasLength(2));
    });

    test('closing and reopening name the status', () async {
      await actions().setClosed('T1', closed: true);
      await actions().setClosed('T1', closed: false);

      expect(api.of('UpdateTicketStatus').map((call) => call.body['status']), [
        'TICKET_STATUS_CLOSED',
        'TICKET_STATUS_OPEN',
      ]);
    });
  });
}
