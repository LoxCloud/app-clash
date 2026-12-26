import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';

/// Every `ProxyOrderService` method is behind the backend's `accessUser` guard.
/// A call without a bearer token is answered 401, and each of those 401s would
/// also spend the one-shot refresh token — so the sync has to send the token
/// itself rather than lean on the client's retry.
void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  group('the order calls carry the access token', () {
    test('the first request already has it, with no refresh spent', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
        requireBearer: 'access-1',
      );
      var refreshes = 0;
      final client = LoxApiClient(
        baseUrl: server.baseUrl,
        refresh: () async {
          refreshes++;
          return 'access-2';
        },
      );
      final writer = FakeLoxProfileWriter();
      final sync = LoxOrderSync(
        client: client,
        writer: writer,
        store: LoxManagedProfileStore(),
        accessToken: () => 'access-1',
      );

      final state = await sync.sync();

      expect(state.error, isNull, reason: 'a 401 would show up here');
      expect(writer.profiles, hasLength(1));
      expect(
        refreshes,
        0,
        reason: 'the token was sent up front, so nothing needed renewing',
      );
      expect(
        server.requests.where(
          (request) => request.uri.path.contains('ProxyOrderService'),
        ),
        isNotEmpty,
      );
      for (final request in server.requests.where(
        (request) => request.uri.path.contains('ProxyOrderService'),
      )) {
        expect(
          request.header('authorization'),
          'Bearer access-1',
          reason: request.uri.path,
        );
      }
    });

    test(
      'GetProxyOrderList, GetProxyPlans and GetProxyOrder all send it',
      () async {
        serveLoxOrders(
          server: server,
          orders: [loxTestOrder(id: '9001')],
          requireBearer: 'access-1',
        );
        final sync = LoxOrderSync(
          client: LoxApiClient(baseUrl: server.baseUrl),
          writer: FakeLoxProfileWriter(),
          store: LoxManagedProfileStore(),
          accessToken: () => 'access-1',
        );

        await sync.sync();

        final paths = server.requests
            .map((request) => request.uri.path)
            .where((path) => path.contains('ProxyOrderService'))
            .toSet();
        expect(
          paths,
          containsAll([
            '/api/rpc/api.v1.ProxyOrderService/GetProxyOrderList',
            '/api/rpc/api.v1.ProxyOrderService/GetProxyPlans',
            '/api/rpc/api.v1.ProxyOrderService/GetProxyOrder',
          ]),
        );
        for (final request in server.requests.where(
          (request) => request.uri.path.contains('ProxyOrderService'),
        )) {
          expect(request.header('authorization'), 'Bearer access-1');
        }
      },
    );

    test('a sync without a token is refused, not silently anonymous', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
        requireBearer: 'access-1',
      );
      final writer = FakeLoxProfileWriter();
      final sync = LoxOrderSync(
        client: LoxApiClient(baseUrl: server.baseUrl),
        writer: writer,
        store: LoxManagedProfileStore(),
        accessToken: () => null,
      );

      final state = await sync.sync();

      expect(state.error, isNotNull);
      expect(writer.profiles, isEmpty);
    });
  });
}
