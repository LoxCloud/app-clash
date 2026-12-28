import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_diagnostics.dart';
import 'package:fl_clash/views/lox_plan_detail.dart';
import 'package:fl_clash/views/lox_request_stats.dart';
import 'package:fl_clash/views/lox_tickets.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_lox_api.dart';
import '../helpers/lox_pages.dart';

const _user = LoxUser(id: '9', email: 'a@b.test', name: 'Ada');

Map<String, Object?> _ticket(String status) => {
  'id': 'T1',
  'userId': '9',
  'subject': 'Slow',
  'description': 'It is slow.',
  'status': status,
  'createdAt': '1000',
  'replies': [
    {'userId': '2', 'content': 'Try another node.', 'createdAt': '5000'},
  ],
};

FakeLoxApi _tickets([String status = 'TICKET_STATUS_OPEN']) => FakeLoxApi({
  'ListTickets': () => {
    'tickets': [_ticket(status)],
  },
  'GetTicket': () => {'ticket': _ticket(status)},
});

const _report = LoxDiagnostics(
  entries: [
    (check: LoxCheck.service, result: LoxCheckResult.passed, note: '80 ms'),
    (check: LoxCheck.core, result: LoxCheckResult.failed, note: 'x'),
  ],
  report: 'App: 1.0',
);

void main() {
  testWidgets('a ticket shows who wrote what', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      api: _tickets(),
      page: const LoxTicketsView(),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Slow'));
    await tester.pumpAndSettle();

    expect(find.text('You'), findsOneWidget);
    expect(find.text('It is slow.'), findsOneWidget);
    expect(find.text('Support'), findsOneWidget);
    expect(find.text('Try another node.'), findsOneWidget);
  });

  testWidgets('a reply that was refused stays in the field', (tester) async {
    final api = _tickets();
    api.answers['ReplyTicket'] = () => throw loxRefused;
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxTicketView(id: 'T1'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'Thanks');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(find.text('refused by the server'), findsOneWidget);
    expect(find.text('Thanks'), findsOneWidget);

    api.answers.remove('ReplyTicket');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(find.text('Thanks'), findsNothing);
  });

  testWidgets('a reply whose answer was lost is not called failed', (
    tester,
  ) async {
    final api = _tickets();
    api.answers['ReplyTicket'] = () => throw loxAnswerLost;
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxTicketView(id: 'T1'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'Thanks');
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();

    expect(find.textContaining('may already have been sent'), findsOneWidget);
  });

  testWidgets('a closed ticket can only be reopened', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      api: _tickets('TICKET_STATUS_CLOSED'),
      page: const LoxTicketView(id: 'T1'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reopen ticket'), findsOneWidget);
    expect(find.text('Send'), findsNothing);
  });

  testWidgets('diagnostics are attached only after they were shown', (
    tester,
  ) async {
    final api = _tickets();
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      diagnostics: _report,
      page: const LoxTicketForm(subject: '#7 '),
    );
    await tester.enterText(find.byType(EditableText).last, 'Help');
    expect(find.text('App: 1.0'), findsNothing);
    await tester.tap(find.text('Attach diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('App: 1.0'), findsOneWidget);

    await tester.tap(find.byTooltip('Submit'));
    await tester.pumpAndSettle();

    expect(api.of('CreateTicket').single.body, {
      'subject': '#7',
      'description': 'Help\n\n---\nApp: 1.0',
    });
  });

  testWidgets('an empty ticket is not sent', (tester) async {
    final api = _tickets();
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxTicketForm(),
    );
    await tester.tap(find.byTooltip('Submit'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Subject'), findsWidgets);
    expect(api.of('CreateTicket'), isEmpty);
  });

  testWidgets('a failed check says what to do', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      diagnostics: _report,
      page: const LoxDiagnosticsView(),
    );
    await tester.pumpAndSettle();

    expect(find.text('Working · 80 ms'), findsOneWidget);
    expect(find.text('Not running. Restart the app.'), findsOneWidget);
    expect(find.text('App: 1.0'), findsOneWidget);
    expect(find.text('New ticket'), findsOneWidget);
  });

  testWidgets('the trend follows the range chosen', (tester) async {
    final api = FakeLoxApi({
      'GetOrderAccessStats': () => {
        'summary': {'requestCount': '42'},
        'series': [
          {'bucketStart': '86400', 'requestCount': '42'},
        ],
        'topNodes': [
          {'nodeName': 'Hong Kong 1', 'requestCount': '42'},
        ],
      },
    });
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxRequestStatsView(orderId: '7'),
    );
    await tester.pumpAndSettle();
    expect(find.text('42 requests'), findsNWidgets(2));
    expect(find.text('Hong Kong 1'), findsOneWidget);

    await tester.tap(find.text('24 hours'));
    await tester.pumpAndSettle();

    expect(api.calls.map((call) => call.body['bucket']), [
      'ACCESS_STATS_BUCKET_DAY',
      'ACCESS_STATS_BUCKET_HOUR',
    ]);
  });

  testWidgets('statistics that are down can be tried again', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      api: FakeLoxApi({'GetOrderAccessStats': () => throw loxRefused}),
      page: const LoxRequestStatsView(orderId: '7'),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ActivityIndicator), findsNothing);
    expect(find.text('refused by the server'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('a plan can be renamed', (tester) async {
    final api = FakeLoxApi();
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      orderState: const LoxOrderState(
        orders: [
          LoxOrder(id: '7', status: LoxOrderStatus.active, label: 'Home'),
        ],
        synced: true,
      ),
      page: const LoxPlanDetailView(orderId: '7'),
    );
    await tester.tap(find.text('Plan name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Office');
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(api.of('UpdateProxyOrderComment').single.body, {
      'orderId': '7',
      'comment': 'Office',
    });
  });
}
