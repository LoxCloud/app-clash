import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/lox_top_up.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_lox_api.dart';
import '../helpers/lox_pages.dart';

const _user = LoxUser(id: '9', email: 'a@b.test', name: 'Ada', money: 20);

Map<String, Object?> _methods() => {
  'methods': [
    {'id': '12', 'name': 'Alipay', 'vendor': 'xl', 'method': 'alipay'},
    {'id': '21', 'name': 'USDT', 'vendor': 'usdt'},
  ],
};

void main() {
  late FakeLoxApi api;
  late List<Object?> charges;

  setUp(() {
    charges = const [];
    api = FakeLoxApi({
      'GetPayMethods': _methods,
      'GetUserChargeOrders': () => {'orders': charges},
      'NewPayment': () => {
        'paymentUrl': 'https://pay.test/1',
        'qrCode': 'weixin://wxpay/a',
      },
    });
  });

  Future<void> pump(WidgetTester tester, {Widget? page}) async {
    tester.view.physicalSize = const Size(1200, 3600);
    addTearDown(tester.view.resetPhysicalSize);
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: page ?? const LoxTopUpView(),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  void charge(String status) => charges = [
    {'id': '1', 'money': 50, 'chargeTypeId': 12, 'status': status},
  ];

  testWidgets('pays the amount and method chosen', (tester) async {
    await pump(tester);
    expect(find.text('¥20.00'), findsOneWidget);

    await tap(tester, 'USDT');
    await tap(tester, '¥50');
    await tap(tester, 'Continue to payment');

    expect(api.of('NewPayment').single.body, {
      'vendor': 'usdt',
      'method': '',
      'amount': 50.0,
    });
    expect(find.byType(QrCodeView), findsOneWidget);
    expect(find.text('Waiting for payment'), findsOneWidget);

    await tap(tester, 'Open the payment page');
    expect(find.textContaining('https://pay.test/1'), findsOneWidget);
  });

  testWidgets('an amount out of range is not sent', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(EditableText), '0.5');
    await tap(tester, 'Continue to payment');

    expect(find.textContaining('from ¥1 to ¥100000'), findsOneWidget);
    expect(api.of('NewPayment'), isEmpty);
  });

  testWidgets('a lost answer can be tried again', (tester) async {
    final answer = api.answers['NewPayment']!;
    api.answers['NewPayment'] = () => throw loxAnswerLost;
    await pump(tester);
    await tap(tester, 'Continue to payment');
    expect(find.textContaining('You have not paid anything'), findsOneWidget);
    expect(api.of('NewPayment'), hasLength(1));

    api.answers['NewPayment'] = answer;
    await tap(tester, 'Continue to payment');
    expect(find.text('Waiting for payment'), findsOneWidget);
  });

  testWidgets('shows the payment arrive, then stops asking', (tester) async {
    await pump(tester);
    await tap(tester, '¥50');
    await tap(tester, 'Continue to payment');

    charge('PAY_STATUS_SUCCESS');
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Paid'), findsOneWidget);
    expect(find.byType(QrCodeView), findsNothing);
    expect(find.text('Open the payment page'), findsNothing);

    final asked = api.of('GetUserChargeOrders').length;
    await tester.pump(const Duration(minutes: 1));
    expect(api.of('GetUserChargeOrders'), hasLength(asked));
  });

  testWidgets('only a check asked for reports a failure', (tester) async {
    await pump(tester);
    await tap(tester, 'Continue to payment');
    api.answers['GetUserChargeOrders'] = () => throw loxRefused;

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('refused by the server'), findsNothing);

    await tap(tester, 'Check the result');
    expect(find.text('refused by the server'), findsOneWidget);
    expect(find.text('Waiting for payment'), findsOneWidget);
  });

  testWidgets('methods that did not load can be loaded again', (tester) async {
    api.answers['GetPayMethods'] = () => throw loxRefused;
    await pump(tester);
    expect(find.text('Continue to payment'), findsNothing);

    api.answers['GetPayMethods'] = _methods;
    await tap(tester, 'refused by the server');
    expect(find.text('Alipay'), findsOneWidget);
  });

  testWidgets('the history names the method and the state', (tester) async {
    charge('PAY_STATUS_REFUND');
    await pump(tester, page: const LoxChargesView());

    expect(find.text('¥50.00'), findsOneWidget);
    expect(find.text('Refunded · Alipay'), findsOneWidget);
  });

  testWidgets('an empty history says so', (tester) async {
    await pump(tester, page: const LoxChargesView());

    expect(find.text('No top-ups yet'), findsOneWidget);
  });
}
