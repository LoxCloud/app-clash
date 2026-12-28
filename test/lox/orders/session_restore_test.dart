import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';

void main() {
  late LoxTestServer server;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await startLoxTestServer();
    container = ProviderContainer(
      overrides: [
        loxTokenStoreProvider.overrideWithValue(
          InMemoryLoxTokenStore(
            LoxSession(
              accessToken: 'access-1',
              refreshToken: 'refresh-1',
              expiredAt: DateTime.utc(2099),
              refreshTokenExpiredAt: DateTime.utc(2099),
            ),
          ),
        ),
        loxProfileWriterProvider.overrideWithValue(FakeLoxProfileWriter()),
        loxApiClientProvider.overrideWith(
          (ref) => LoxApiClient(baseUrl: server.baseUrl),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> settled() async {
    while (container.read(loxOrderStateProvider).syncing) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a launch syncs the plans once the Core is up', () async {
    serveLoxOrders(
      server: server,
      orders: [loxTestOrder(id: '9001')],
    );
    container.listen(loxSessionRestoreProvider, (_, _) {});
    await container.read(loxSessionRestoreProvider.future);
    await pumpEventQueue();
    bool synced() => server.requests.any(
      (request) => request.uri.path.endsWith('/GetClientBootstrap'),
    );
    expect(synced(), isFalse);

    container.read(initProvider.notifier).value = true;
    await pumpEventQueue();
    await settled();

    expect(synced(), isTrue);
    expect(container.read(loxOrderStateProvider).managed, hasLength(1));
  });

  test('a failed refresh keeps the plans it had', () async {
    serveLoxOrders(
      server: server,
      orders: [loxTestOrder(id: '9001')],
    );
    final orders = container.read(loxOrderStateProvider.notifier);
    await orders.refresh();
    server.reset();
    server.json({'code': 'internal', 'message': 'down'}, status: 500);

    await orders.refresh();

    final state = container.read(loxOrderStateProvider);
    expect(state.orders, hasLength(1));
    expect(state.error, isNotNull);
    expect(state.syncing, isFalse);
  });
}
