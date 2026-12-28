import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';

final class _Orders extends LoxOrderController {
  var syncs = 0;

  @override
  Future<void> refresh() async {
    syncs++;
    state = const LoxOrderState(synced: true);
  }
}

final class _Auth extends LoxAuthRepository {
  _Auth()
    : super(
        client: LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:9')),
        store: InMemoryLoxTokenStore(),
      );

  var userReads = 0;
  LoxSession? renewed;

  @override
  Future<LoxUser?> loadUser() async {
    userReads++;
    return null;
  }

  @override
  Future<LoxSession?> refresh() async => renewed;
}

void main() {
  late FakeLoxApi api;
  late _Orders orders;
  late _Auth auth;
  late ProviderContainer container;

  setUp(() {
    api = FakeLoxApi();
    orders = _Orders();
    auth = _Auth();
    container = ProviderContainer(
      overrides: [
        loxSessionApiProvider.overrideWithValue(api),
        loxOrderStateProvider.overrideWith(() => orders),
        loxAuthRepositoryProvider.overrideWithValue(auth),
      ],
    );
    container.read(loxOrderStateProvider);
  });
  tearDown(() => container.dispose());

  LoxOrderActions actions() => container.read(loxOrderActionsProvider);

  Future<T> read<T>(FutureProvider<T> provider) {
    container.listen(provider, (_, _) {});
    return container.read(provider.future);
  }

  test('sells only what is in stock and has a price', () async {
    api.answers['GetPlanList'] = () => {
      'plans': [
        {
          'id': '1',
          'name': 'A',
          'stock': '5',
          'monthPrice': 10,
          'yearPrice': 0,
        },
        {'id': '2', 'name': 'B', 'stock': '0', 'monthPrice': 10},
        {'id': '3', 'name': 'C', 'stock': '5'},
        {'id': '4', 'name': 'D', 'monthPrice': 10},
      ],
    };

    final offers = await read(loxPlanOffersProvider);

    expect(offers.map((offer) => offer.name), ['A']);
    expect(offers.single.prices, {1: 10.0});
  });

  test('a period that would cost nothing is not offered', () async {
    api.answers['GetEarlyRenewalInfo'] = () => {
      'price': api.of('GetEarlyRenewalInfo').length == 1 ? 9.5 : 0,
      'extendedTime': '${20 * Duration.secondsPerDay}',
    };

    final quotes = await read(loxRenewalQuotesProvider('7'));

    expect(quotes.values, [(price: 9.5, earlyDays: 20)]);
  });

  test('a payment is sent once, then reads the balance and plans', () async {
    expect(await actions().buy(3, months: 6), LoxChangeOutcome.done);

    final call = api.calls.single;
    expect(call.method, 'CreateProxyOrder');
    expect(call.once, isTrue);
    expect(call.body, {'planId': 3, 'month': 6});
    expect(auth.userReads, 1);
    expect(orders.syncs, 1);
  });

  test('each renewal goes to its own call', () async {
    await actions().renew('7', months: 3, early: false);
    await actions().renew('7', months: 1, early: true);

    expect(api.calls.map((call) => call.method), [
      'RenewProxyOrder',
      'SubmitEarlyRenewal',
    ]);
    expect(api.calls.every((call) => call.once), isTrue);
  });

  test('a payment whose answer was lost is unconfirmed', () async {
    api.answers['RenewProxyOrder'] = () => throw loxAnswerLost;

    expect(
      await actions().renew('7', months: 1, early: false),
      LoxChangeOutcome.unconfirmed,
    );
    expect(auth.userReads, 1);
  });

  test('renews until an order has been over for a month', () {
    final now = DateTime.utc(2026, 12, 29);
    bool renews(LoxOrderStatus status, int daysAgo) => canRenewLoxOrder(
      LoxOrder(
        id: '7',
        status: status,
        expireTime: now.subtract(Duration(days: daysAgo)),
      ),
      now: now,
    );

    expect(renews(LoxOrderStatus.active, -5), isTrue);
    expect(renews(LoxOrderStatus.expired, 29), isTrue);
    expect(renews(LoxOrderStatus.expired, 30), isFalse);
    expect(renews(LoxOrderStatus.cancelled, 1), isFalse);
  });

  group('signing out other devices', () {
    LoxSecurityActions security() => container.read(loxSecurityActionsProvider);

    test('keeps the token renewed just before', () async {
      auth.renewed = const LoxSession(accessToken: 'a', refreshToken: 'fresh');
      api.answers['RevokeOtherRefreshTokens'] = () => {'revokedCount': '2'};

      expect(await security().signOutOthers(), 2);
      expect(api.calls.single.body, {'currentRefreshToken': 'fresh'});
    });

    test('is not asked for without a renewed session', () async {
      await expectLater(
        security().signOutOthers(),
        throwsA(isA<LoxRpcException>()),
      );
      expect(api.calls, isEmpty);
    });
  });

  test('a two-factor setup never prints its secret', () async {
    api.answers['Enable2FA'] = () => {
      'secret': 'S3CRET',
      'qrCode': 'otpauth://totp/x?secret=S3CRET',
      'backupCodes': ['b1'],
    };
    final setup = await container
        .read(loxSecurityActionsProvider)
        .startTwoFactor();

    expect(setup.backupCodes, ['b1']);
    expect('$setup', isNot(contains('S3CRET')));
  });
}
