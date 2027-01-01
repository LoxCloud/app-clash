import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';

const _method = LoxPayMethod(
  id: 12,
  name: 'Alipay',
  vendor: 'xl',
  method: 'alipay',
);

Map<String, Object?> _charge(int id, num money, [String? status]) => {
  'id': '$id',
  'money': money,
  'chargeTypeId': 12,
  'status': status ?? 'PAY_STATUS_PENDING',
  'initTime': '1798502400',
};

void main() {
  late FakeLoxApi api;
  late ProviderContainer container;

  setUp(() {
    api = FakeLoxApi();
    container = ProviderContainer(
      overrides: [loxSessionApiProvider.overrideWithValue(api)],
    );
  });
  tearDown(() => container.dispose());

  LoxTopUpActions actions() => container.read(loxTopUpActionsProvider);

  test('takes only amounts the backend accepts', () {
    expect(parseLoxTopUp(' 20 '), 20);
    expect(parseLoxTopUp('1,5'), 1.5);
    expect(parseLoxTopUp('100000'), 100000);
    for (final text in ['', '0.99', '100000.01', '1.234', '-5', '1e3', 'x']) {
      expect(parseLoxTopUp(text), isNull, reason: text);
    }
  });

  test('a payment is opened once, with the method chosen', () async {
    api.answers['NewPayment'] = () => {'paymentUrl': 'https://pay.test/1'};

    final payment = await actions().start(_method, 20);

    final call = api.of('NewPayment').single;
    expect(call.once, isTrue);
    expect(call.body, {'vendor': 'xl', 'method': 'alipay', 'amount': 20.0});
    expect(payment.url, Uri.parse('https://pay.test/1'));
    expect(payment.qrCode, isEmpty);
  });

  test('a code that is a link opens too, and an app link only scans', () async {
    api.answers['NewPayment'] = () => {'qrCode': 'https://qr.test/a'};
    expect((await actions().start(_method, 20)).url?.host, 'qr.test');

    api.answers['NewPayment'] = () => {'qrCode': 'weixin://wxpay/a'};
    final payment = await actions().start(_method, 20);
    expect(payment.url, isNull);
    expect(payment.qrCode, 'weixin://wxpay/a');
    expect('$payment', isNot(contains('wxpay')));
  });

  test('an answer with no way to pay is a failure', () async {
    api.answers['NewPayment'] = () => {'paymentUrl': 'javascript:alert(1)'};

    await expectLater(
      actions().start(_method, 20),
      throwsA(isA<LoxRpcException>()),
    );
  });

  test('an older charge of the same amount is not taken for it', () async {
    var charges = [_charge(5, 20, 'PAY_STATUS_SUCCESS')];
    api.answers['GetUserChargeOrders'] = () => {'orders': charges};
    api.answers['NewPayment'] = () => {'paymentUrl': 'https://pay.test/1'};
    final payment = await actions().start(_method, 20);

    expect(await actions().check(payment), isNull);

    charges = [_charge(7, 50, 'PAY_STATUS_SUCCESS'), _charge(6, 20)];
    expect(await actions().check(payment), LoxChargeStatus.pending);
  });

  test('charges are read newest first', () async {
    api.answers['GetUserChargeOrders'] = () => {
      'orders': [_charge(1, 5), _charge(3, 9.5, 'LATER'), {}],
    };

    final charges = await actions().charges();

    expect(charges.map((charge) => charge.id), [3, 1]);
    expect(charges.first.status, LoxChargeStatus.unknown);
    expect(charges.first.money, 9.5);
    expect(charges.first.createdAt, isNotNull);
  });
}
