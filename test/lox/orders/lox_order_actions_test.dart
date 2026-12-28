import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';

final class _Orders extends LoxOrderController {
  var syncs = 0;
  String? error;

  @override
  Future<void> refresh() async {
    syncs++;
    state = LoxOrderState(synced: true, error: error);
  }
}

void main() {
  late FakeLoxApi api;
  late _Orders orders;
  late ProviderContainer container;

  setUp(() {
    api = FakeLoxApi();
    orders = _Orders();
    container = ProviderContainer(
      overrides: [
        loxSessionApiProvider.overrideWithValue(api),
        loxOrderStateProvider.overrideWith(() => orders),
      ],
    );
    container.read(loxOrderStateProvider);
  });
  tearDown(() => container.dispose());

  Future<LoxChangeOutcome> reset() => container
      .read(loxOrderActionsProvider)
      .resetSubscription('7', resetCredentials: true);

  test('a reset is sent once and followed by a sync', () async {
    expect(await reset(), LoxChangeOutcome.done);

    final call = api.calls.single;
    expect(call.method, 'ResetOrderSubscriptionPassword');
    expect(call.once, isTrue);
    expect(call.body, {'orderId': '7', 'resetUuid': true});
    expect(orders.syncs, 1);
  });

  test('a sync that failed after the reset is told apart', () async {
    orders.error = 'offline';

    expect(await reset(), LoxChangeOutcome.notSynced);
  });

  test('a lost answer still syncs, and is never called done', () async {
    api.answers['ResetOrderSubscriptionPassword'] = () => throw loxAnswerLost;

    expect(await reset(), LoxChangeOutcome.unconfirmed);
    expect(orders.syncs, 1);
  });

  test('a refusal changes nothing', () async {
    api.answers['ResetOrderSubscriptionPassword'] = () => throw loxRefused;

    await expectLater(reset(), throwsA(loxRefused));
    expect(orders.syncs, 0);
  });
}
