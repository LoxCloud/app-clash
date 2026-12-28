import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 28);
const _signedIn = (loggedIn: true, user: LoxUser(id: '1', email: 'a@b.test'));
const _signedOut = (loggedIn: false, user: null);
const _active = LoxOrder(id: '1', status: LoxOrderStatus.active);
const _expired = LoxOrder(id: '1', status: LoxOrderStatus.expired);
const _managed = [LoxManagedProfile(orderId: '1', profileId: 7, label: 'Pro')];

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

Profile _profile(int id, {int used = 1, DateTime? expire}) => Profile(
  id: id,
  label: 'Pro',
  autoUpdateDuration: const Duration(days: 1),
  subscriptionInfo: SubscriptionInfo(
    download: used,
    total: 10,
    expire: _seconds(expire ?? DateTime(2027)),
  ),
);

LoxPlanStatus? _statusOf({
  LoxAccount account = _signedIn,
  bool restoring = false,
  LoxOrderState orders = const LoxOrderState(),
  Profile? profile,
}) => loxPlanStatusOf(
  account: account,
  restoring: restoring,
  orders: orders,
  profile: profile,
  now: _now,
);

void main() {
  test('without a profile, each account state has a way on', () {
    LoxPlanPhase? phase({
      LoxAccount account = _signedIn,
      bool restoring = false,
      LoxOrderState orders = const LoxOrderState(),
    }) => _statusOf(
      account: account,
      restoring: restoring,
      orders: orders,
    )?.phase;

    expect(phase(account: _signedOut), LoxPlanPhase.signedOut);
    expect(phase(account: _signedOut, restoring: true), LoxPlanPhase.loading);
    expect(phase(), LoxPlanPhase.loading, reason: 'nothing has synced yet');
    expect(
      phase(orders: const LoxOrderState(synced: true)),
      LoxPlanPhase.noPlan,
    );
    expect(
      phase(orders: const LoxOrderState(error: 'offline')),
      LoxPlanPhase.failed,
    );
    expect(
      phase(orders: const LoxOrderState(synced: true, orders: [_expired])),
      LoxPlanPhase.ended,
    );
  });

  test('the selected plan reads its figures from its profile', () {
    LoxPlanStatus? selected(Profile profile, {String? error}) => _statusOf(
      orders: LoxOrderState(managed: _managed, error: error),
      profile: profile,
    );

    final active = selected(_profile(7), error: 'offline');
    expect(active?.phase, LoxPlanPhase.active);
    expect(active?.traffic?.total, 10);
    expect(active?.error, 'offline', reason: 'the figures may be old');
    expect(selected(_profile(7, used: 10))?.phase, LoxPlanPhase.exhausted);
    expect(
      selected(_profile(7, expire: DateTime(2026)))?.phase,
      LoxPlanPhase.ended,
    );
  });

  test('a profile of the user\'s own is left alone, but a plan is offered', () {
    final own = _profile(8);

    expect(_statusOf(account: _signedOut, profile: own), isNull);
    expect(
      _statusOf(orders: const LoxOrderState(synced: true), profile: own),
      isNull,
    );
    final offered = _statusOf(
      orders: const LoxOrderState(
        synced: true,
        orders: [_active],
        managed: _managed,
      ),
      profile: own,
    );
    expect(offered?.phase, LoxPlanPhase.unselected);
    expect(offered?.profileId, 7);
  });
}
