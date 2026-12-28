import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/views/lox_billing.dart';
import 'package:fl_clash/views/lox_plan_detail.dart';
import 'package:fl_clash/views/lox_security.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_lox_api.dart';
import '../helpers/lox_pages.dart';

const _user = LoxUser(id: '9', email: 'a@b.test', name: 'Ada', money: 20);

const _offer = LoxPlanOffer(
  id: 3,
  name: 'Basic',
  trafficGb: 100,
  prices: {1: 10, 12: 90},
);

final _now = DateTime.utc(2026, 12, 29);

LoxOrderState _state(LoxOrderStatus status, {int daysLeft = 10}) =>
    LoxOrderState(
      orders: [
        LoxOrder(
          id: '7',
          status: status,
          label: 'Home',
          expireTime: _now.add(Duration(days: daysLeft)),
        ),
      ],
      synced: true,
    );

void main() {
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.resetPhysicalSize);
  }

  Future<void> confirm(WidgetTester tester, String action) async {
    await tester.tap(find.widgetWithText(ListItem, action));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, action));
    await tester.pumpAndSettle();
  }

  testWidgets('the store lists plans with the balance', (tester) async {
    tall(tester);
    await pumpLoxPage(
      tester,
      user: _user,
      api: FakeLoxApi({
        'GetPlanList': () => {
          'plans': [
            {
              'id': '3',
              'name': 'Basic',
              'stock': '1',
              'traffic': '100',
              'monthPrice': 10,
            },
          ],
        },
      }),
      page: const LoxStoreView(),
    );
    await tester.pumpAndSettle();

    expect(find.text('¥20.00'), findsOneWidget);
    expect(find.text('Basic'), findsOneWidget);
    expect(find.text('100 GB per month · from ¥10.00'), findsOneWidget);
  });

  testWidgets('buying asks first and sends the period chosen', (tester) async {
    tall(tester);
    final api = FakeLoxApi();
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxOfferView(offer: _offer),
    );
    await tester.tap(find.text('12 months'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buy'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Buy Basic for 12 months? Up to ¥90.00'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.of('CreateProxyOrder'), isEmpty);

    await confirm(tester, 'Buy');
    expect(api.of('CreateProxyOrder').single.body, {'planId': 3, 'month': 12});
  });

  testWidgets('a balance too low says so and can be tried again', (
    tester,
  ) async {
    tall(tester);
    await pumpLoxPage(
      tester,
      user: _user,
      api: FakeLoxApi({
        'CreateProxyOrder': () => throw const LoxRpcException(
          connectCode: LoxConnectCode.invalidArgument,
          message: 'user balance is not enough',
          bizCode: 1001,
          httpStatus: 400,
        ),
      }),
      page: const LoxOfferView(offer: _offer),
    );
    await confirm(tester, 'Buy');

    expect(find.text('Your balance is too low. Top up first.'), findsOneWidget);
    expect(find.text('Buy'), findsOneWidget);
  });

  testWidgets('a payment that may have gone through cannot be repeated', (
    tester,
  ) async {
    tall(tester);
    final api = FakeLoxApi({'CreateProxyOrder': () => throw loxAnswerLost});
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxOfferView(offer: _offer),
    );
    await confirm(tester, 'Buy');

    expect(
      find.textContaining('may already have been charged'),
      findsOneWidget,
    );
    expect(find.text('Buy'), findsNothing);
    expect(api.of('CreateProxyOrder'), hasLength(1));
  });

  testWidgets('an early renewal is quoted for one month', (tester) async {
    tall(tester);
    final api = FakeLoxApi({
      'GetEarlyRenewalInfo': () => {
        'price': 9.5,
        'extendedTime': '${20 * Duration.secondsPerDay}',
      },
    });
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxRenewView(orderId: '7', early: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 month'), findsOneWidget);
    expect(find.text('3 months'), findsNothing);
    expect(find.textContaining('gets 20 more days'), findsOneWidget);

    await confirm(tester, 'Renew early');
    expect(api.of('SubmitEarlyRenewal').single.body, {
      'orderId': '7',
      'month': 1,
    });
  });

  testWidgets('an upgrade whose answer was lost keeps its token', (
    tester,
  ) async {
    tall(tester);
    final token = 'f' * 64;
    final api = FakeLoxApi({
      'GetProxyOrderUpgradeOptions': () => {
        'plans': [
          {'id': '4', 'name': 'Pro', 'traffic': '500'},
        ],
      },
      'PreviewProxyOrderUpgrade': () => {
        'token': token,
        'targetPlan': {'id': '4', 'name': 'Pro', 'traffic': '500'},
      },
      'SubmitProxyOrderUpgrade': () => throw loxAnswerLost,
    });
    await pumpLoxPage(
      tester,
      user: _user,
      api: api,
      page: const LoxUpgradeView(orderId: '7'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pro'));
    await tester.pumpAndSettle();
    await confirm(tester, 'Upgrade');
    expect(find.text('Choose another plan'), findsNothing);

    api.answers['SubmitProxyOrderUpgrade'] = () =>
        throw loxAnswerLost.asNeverSent();
    await tester.tap(find.text('Check the result'));
    await tester.pumpAndSettle();

    api.answers.remove('SubmitProxyOrderUpgrade');
    await tester.tap(find.text('Check the result'));
    await tester.pumpAndSettle();

    expect(
      api.of('SubmitProxyOrderUpgrade').map((call) => call.body['token']),
      [token, token, token],
    );
  });

  testWidgets('an upgrade that is not open says why', (tester) async {
    await pumpLoxPage(
      tester,
      user: _user,
      api: FakeLoxApi({
        'GetProxyOrderUpgradeOptions': () => {'unavailableReason': 'not yet'},
      }),
      page: const LoxUpgradeView(orderId: '7'),
    );
    await tester.pumpAndSettle();

    expect(find.text('not yet'), findsOneWidget);
  });

  testWidgets('a plan that ended long ago cannot be renewed', (tester) async {
    tall(tester);
    for (final (status, daysLeft, renews, early) in [
      (LoxOrderStatus.active, 10, true, true),
      (LoxOrderStatus.expired, -5, true, false),
      (LoxOrderStatus.expired, -40, false, false),
    ]) {
      await pumpLoxPage(
        tester,
        user: _user,
        orderState: _state(status, daysLeft: daysLeft),
        clock: () => _now,
        page: LoxPlanDetailView(key: UniqueKey(), orderId: '7'),
      );

      expect(find.text('Renew'), renews ? findsOneWidget : findsNothing);
      expect(find.text('Renew early'), early ? findsOneWidget : findsNothing);
    }
  });

  group('account security', () {
    testWidgets('a password is checked before it is sent', (tester) async {
      tall(tester);
      final api = FakeLoxApi();
      await pumpLoxPage(
        tester,
        user: _user,
        api: api,
        page: const LoxPasswordForm(),
      );
      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'old-password');
      await tester.enterText(fields.at(1), 'new-password');
      await tester.enterText(fields.at(2), 'other');
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(find.text('The new passwords do not match.'), findsOneWidget);
      expect(api.calls, isEmpty);

      await tester.enterText(fields.at(2), 'new-password');
      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(api.calls.single.body, {
        'oldPassword': 'old-password',
        'newPassword': 'new-password',
      });
    });

    testWidgets('two-factor needs a code before it is on', (tester) async {
      tall(tester);
      final api = FakeLoxApi({
        'Verify2FA': () => throw const LoxRpcException(
          connectCode: LoxConnectCode.invalidArgument,
          message: 'invalid code',
          httpStatus: 400,
        ),
      });
      await pumpLoxPage(
        tester,
        user: _user,
        api: api,
        page: const LoxTwoFactorForm(
          setup: LoxTwoFactorSetup(
            secret: 'KEY',
            url: 'otpauth://totp/x',
            backupCodes: ['b1', 'b2'],
          ),
        ),
      );
      expect(find.text('KEY'), findsOneWidget);
      expect(find.text('b1\nb2'), findsOneWidget);

      await tester.enterText(find.byType(EditableText).last, '123456');
      await tester.tap(find.byTooltip('Verify'));
      await tester.pumpAndSettle();

      expect(find.text('That code was not accepted.'), findsOneWidget);
    });

    testWidgets('lists where the account was used', (tester) async {
      tall(tester);
      await pumpLoxPage(
        tester,
        user: _user,
        api: FakeLoxApi({
          'GetRecentLogins': () => {
            'sessions': [
              {'device': 'Mac', 'ip': '192.0.2.1'},
              {'userAgent': 'agent/1'},
            ],
          },
        }),
        page: const LoxSecurityView(),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mac'), findsOneWidget);
      expect(find.text('192.0.2.1'), findsOneWidget);
      expect(find.text('agent/1'), findsOneWidget);
    });
  });
}
