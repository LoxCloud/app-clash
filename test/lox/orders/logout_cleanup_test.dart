import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';

/// The logout boundary: only LoxCloud-managed profiles go, the user's own stay,
/// and a tunnel running a managed profile stops before its config does.
void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  group('logging out', () {
    test('deletes every managed profile and keeps the user own', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      // A profile the user imported by hand: never in the managed table.
      final externalId = writer.seed(orderId: 'external', label: 'My own');
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
      );
      final sync = loxTestSync(server, writer: writer, store: store);
      await sync.sync();
      final managedIds = writer.profiles.keys.toSet()
        ..removeWhere((id) => id == externalId);
      expect(managedIds, hasLength(2));

      await sync.removeAll();

      expect(writer.deleted.toSet(), managedIds);
      expect(writer.profiles.keys, [
        externalId,
      ], reason: 'the hand-imported profile survives');
      expect(await store.read(), isEmpty);
    });

    test('stops the proxy first when it runs a managed profile', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final sync = loxTestSync(server, writer: writer, store: store);
      await sync.sync();
      final id = writer.profiles.keys.single;
      writer.selectedProfileId = id;
      writer.proxyRunning = true;

      await sync.removeAll();

      expect(writer.stoppedFor, [id]);
      expect(writer.deleted, contains(id));
    });

    test('does not stop a proxy running an external profile', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      final externalId = writer.seed(orderId: 'external', label: 'Mine');
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final sync = loxTestSync(server, writer: writer, store: store);
      await sync.sync();
      writer.selectedProfileId = externalId;
      writer.proxyRunning = true;

      await sync.removeAll();

      expect(writer.stoppedFor, isEmpty);
      expect(writer.profiles.keys, [externalId]);
    });

    test('is a no-op when nothing is managed', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      final externalId = writer.seed(orderId: 'external', label: 'Mine');

      await loxTestSync(server, writer: writer, store: store).removeAll();

      expect(writer.deleted, isEmpty);
      expect(writer.profiles.keys, [externalId]);
    });
  });
}
