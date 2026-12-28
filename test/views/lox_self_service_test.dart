import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_account.dart';
import 'package:fl_clash/views/lox_messages.dart';
import 'package:fl_clash/views/lox_plan_detail.dart';
import 'package:fl_clash/views/lox_plans.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_lox_api.dart';
import '../helpers/lox_pages.dart';

const _user = LoxUser(id: '1', email: 'a@b.test', name: 'Ada');

const _orders = LoxOrderState(
  orders: [
    LoxOrder(id: '7', status: LoxOrderStatus.active, label: 'Home'),
    LoxOrder(id: '3', status: LoxOrderStatus.expired, label: 'Old'),
  ],
  unreadMessages: 2,
  synced: true,
);

const _reset = 'ResetOrderSubscriptionPassword';

Future<void> _confirmReset(WidgetTester tester) async {
  await tester.tap(find.text('Reset link'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Reset'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(1200, 3000);
    addTearDown(view.resetPhysicalSize);
  });

  testWidgets('a plan opens its details without being selected', (
    tester,
  ) async {
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      page: const LoxPlansView(),
    );
    await tester.tap(find.byTooltip('Plan details'));
    await tester.pumpAndSettle();

    expect(find.byType(LoxPlanDetailView), findsOneWidget);
    expect(find.text('Reset link'), findsOneWidget);
  });

  testWidgets('a reset says what it breaks before it is sent', (tester) async {
    final api = FakeLoxApi();
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      api: api,
      page: const LoxPlanDetailView(orderId: '7'),
    );
    await tester.tap(find.text('Reset link'));
    await tester.pumpAndSettle();

    expect(find.textContaining('stops working at once'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.of(_reset), isEmpty);

    await _confirmReset(tester);
    expect(api.of(_reset).single.body, {'orderId': '7', 'resetUuid': false});
  });

  testWidgets('a refused reset shows why', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      api: FakeLoxApi({_reset: () => throw loxRefused}),
      page: const LoxPlanDetailView(orderId: '7'),
    );
    await _confirmReset(tester);

    expect(find.text('refused by the server'), findsOneWidget);
    expect(find.text('Reset link'), findsOneWidget);
  });

  testWidgets('a plan that ended has no link to reset', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      page: const LoxPlanDetailView(orderId: '3'),
    );

    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('Reset link'), findsNothing);
  });

  testWidgets('a plan that left the account says so', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      page: const LoxPlanDetailView(orderId: '99'),
    );

    expect(
      find.text('This plan is no longer in your account.'),
      findsOneWidget,
    );
  });

  testWidgets('the account page counts the unread messages', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      page: const LoxAccountView(),
    );

    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('2 unread'), findsOneWidget);
  });

  testWidgets('opening a message reads it', (tester) async {
    final api = FakeLoxApi({
      'ListUserMessages': () => {
        'messages': [
          {
            'id': '5',
            'title': 'Renewed',
            'content': 'Your plan was renewed.',
            'path': '/proxy/order/7',
          },
        ],
        'total': '1',
      },
    });
    await pumpLoxPage(
      tester,
      user: _user,
      orderState: _orders,
      api: api,
      page: const LoxMessagesView(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unread'), findsOneWidget);

    await tester.tap(find.text('Renewed'));
    await tester.pumpAndSettle();

    expect(find.text('Your plan was renewed.'), findsOneWidget);
    expect(find.text('Open in the panel'), findsOneWidget);
    expect(api.of('MarkMessageRead').single.body, {'id': '5'});
  });

  testWidgets('messages that cannot be loaded can be tried again', (
    tester,
  ) async {
    final api = FakeLoxApi({'ListUserMessages': () => throw loxRefused});
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxMessagesView(),
    );
    await tester.pumpAndSettle();
    expect(find.text('refused by the server'), findsOneWidget);

    api.answers.remove('ListUserMessages');
    await tester.tap(find.text('refused by the server'));
    await tester.pumpAndSettle();

    expect(find.byType(NullStatus), findsOneWidget);
    expect(find.text('No messages yet'), findsOneWidget);
  });
}
