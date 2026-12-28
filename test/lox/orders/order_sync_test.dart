import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';

void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  group('an account with no orders', () {
    test('creates no profile and reports the empty state', () async {
      serveLoxOrders(server: server, orders: []);
      final writer = FakeLoxProfileWriter();
      final state = await loxTestSync(server, writer: writer).sync();

      expect(state.orders, isEmpty);
      expect(state.isEmpty, isTrue);
      expect(state.managed, isEmpty);
      expect(writer.profiles, isEmpty);
      expect(state.error, isNull);
    });
  });

  group('an account whose only orders are over', () {
    test('creates no profile and reports them as inactive', () async {
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '1', status: 'expired'),
          loxTestOrder(id: '2', status: 'cancelled'),
        ],
      );
      final writer = FakeLoxProfileWriter();
      final state = await loxTestSync(server, writer: writer).sync();

      expect(writer.profiles, isEmpty);
      expect(state.activeOrders, isEmpty);
      expect(state.hasOnlyInactive, isTrue);
      expect(state.inactiveOrders.map((order) => order.status.label), [
        'Expired',
        'Cancelled',
      ]);
    });
  });

  group('one active order', () {
    test('becomes a managed profile, named as the backend names it', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final writer = FakeLoxProfileWriter();
      final state = await loxTestSync(server, writer: writer).sync();

      expect(writer.profiles, hasLength(1));
      final draft = writer.profiles.values.single;
      expect(draft.orderId, '9001');
      expect(draft.label, 'Standard-9001');
      expect(draft.url.path, '/api/v1/sub/clash/9001');
      expect(state.managed, hasLength(1));
      expect(state.managed.single.orderId, '9001');
    });

    test('carries the traffic and expiry of the hosted profile', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final writer = FakeLoxProfileWriter();
      await loxTestSync(server, writer: writer).sync();

      final info = writer.profiles.values.single.subscription.info;
      expect(info.upload, 1073741824);
      expect(info.download, 2147483648);
      expect(info.total, 10737418240);
      expect(
        info.expireDate?.millisecondsSinceEpoch,
        DateTime.utc(2099, 1, 1).millisecondsSinceEpoch,
        reason:
            'SubscriptionInfoExt.expireDate is built in local time, so '
            'compare the instant rather than the DateTime',
      );
      expect(writer.profiles.values.single.subscription.remaining, 7516192768);
    });

    test('falls back to the LoxCloud label when it has none', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001', label: ' ')],
      );
      final writer = FakeLoxProfileWriter();
      await loxTestSync(server, writer: writer).sync();

      expect(writer.profiles.values.single.label, 'LoxCloud #9001');
    });

    test('asks for the app-managed profile', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: FakeLoxProfileWriter()).sync();

      expect(server.requests.map((request) => request.uri.path), [
        '/api/rpc/api.v1.ClientService/GetClientBootstrap',
        '/api/rpc/api.v1.ClientService/FetchClashProfile',
      ]);
      expect(server.requests.last.json, {
        'orderId': '9001',
        'profileMode': 'CLIENT_PROFILE_MODE_APP_MANAGED',
      });
    });

    test('selects the first managed profile when none is selected', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final writer = FakeLoxProfileWriter();
      await loxTestSync(server, writer: writer).sync();

      expect(writer.selectedProfileId, writer.profiles.keys.single);
    });

    test('leaves an existing selection alone', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      final writer = FakeLoxProfileWriter(selectedProfileId: 7);
      await loxTestSync(server, writer: writer).sync();

      expect(writer.selectedProfileId, 7);
    });
  });

  group('several active orders', () {
    test('all become separate managed profiles', () async {
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
      );
      final writer = FakeLoxProfileWriter();
      final state = await loxTestSync(server, writer: writer).sync();

      expect(writer.profiles, hasLength(2));
      expect(
        writer.profiles.values.map((draft) => draft.label),
        containsAll(['Standard-9001', 'Standard-9002']),
      );
      expect(state.managed, hasLength(2));
      expect(state.managed.map((entry) => entry.orderId), ['9001', '9002']);
    });

    test('selects the first, not the last', () async {
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
      );
      final writer = FakeLoxProfileWriter();
      await loxTestSync(server, writer: writer).sync();

      final firstId = writer.profiles.entries
          .firstWhere((entry) => entry.value.orderId == '9001')
          .key;
      expect(writer.selectedProfileId, firstId);
    });
  });

  group('a refresh', () {
    test('updates the existing profile rather than adding another', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final firstId = writer.profiles.keys.single;

      // The buyer gave the order a note.
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001', label: 'Renamed')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.profiles, hasLength(1), reason: 'no duplicate profile');
      expect(writer.profiles.keys.single, firstId, reason: 'same profile id');
      expect(writer.labels[firstId], 'Renamed');
      expect(writer.deleted, isEmpty);
    });

    test('keeps the user selection on the profile it belongs to', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final id = writer.profiles.keys.single;
      // The writer is the one that preserves selectedMap; the sync must not
      // replace the profile, which is what would drop it.
      writer.selectedProfileId = id;

      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001', label: 'Again')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.profiles.keys.single, id);
      expect(writer.selectedProfileId, id);
    });

    test('updates the subscription info', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final id = writer.profiles.keys.single;
      expect(writer.profiles[id]!.subscription.info.total, 10737418240);

      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
        traffic: '"total":"21474836480","expireAt":"4073500000"',
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.profiles[id]!.subscription.info.total, 21474836480);
    });

    test('follows a changed subscription URL', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final id = writer.profiles.keys.single;

      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(
            id: '9001',
            clashUrl: 'https://sub.test/api/v1/sub/clash/9001?passwd=newpw',
          ),
        ],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(
        writer.profiles[id]!.url.queryParameters['passwd'],
        'newpw',
        reason: 'a rotated password has to reach the profile',
      );
    });
  });

  group('an order that stopped being active', () {
    test('has its managed profile removed', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final removedId = writer.profiles.entries
          .firstWhere((entry) => entry.value.orderId == '9001')
          .key;
      expect(writer.profiles, hasLength(2));

      // 9001 expires.
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001', status: 'expired'),
          loxTestOrder(id: '9002'),
        ],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.deleted, contains(removedId));
      expect(writer.profiles, hasLength(1));
      expect(
        writer.profiles.values.single.orderId,
        '9002',
        reason: 'the still-active order stays',
      );
      expect(await store.profileIdFor('9001'), isNull);
      expect(await store.profileIdFor('9002'), isNotNull);
    });

    test('stops the proxy first when it was using that profile', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final id = writer.profiles.keys.single;
      writer.selectedProfileId = id;
      writer.proxyRunning = true;

      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001', status: 'expired')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.stoppedFor, [
        id,
      ], reason: 'the tunnel must not outlive the config it reads');
      expect(writer.deleted, contains(id));
    });

    test('leaves the proxy alone when it runs another profile', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final expired = writer.profiles.entries
          .firstWhere((entry) => entry.value.orderId == '9001')
          .key;
      final other = writer.profiles.entries
          .firstWhere((entry) => entry.value.orderId == '9002')
          .key;
      writer.selectedProfileId = other;
      writer.proxyRunning = true;

      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001', status: 'expired'),
          loxTestOrder(id: '9002'),
        ],
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(writer.stoppedFor, isEmpty);
      expect(writer.deleted, [expired]);
    });
  });

  group('a failed sync', () {
    test('reports the list failure and changes nothing', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      final id = writer.profiles.keys.single;

      server.reset();

      server.on((uri) => uri.path.endsWith('/GetClientBootstrap'), (
        request,
        _,
      ) {
        request.response.statusCode = 500;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"internal","message":"internal error"}',
        );
      });
      final state = await loxTestSync(
        server,
        writer: writer,
        store: store,
      ).sync();

      expect(state.error, isNotNull);
      expect(writer.profiles.keys, [id], reason: 'the existing profile stays');
      expect(writer.deleted, isEmpty);
    });

    test('keeps the other orders when one subscription fails', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [
          loxTestOrder(id: '9001'),
          loxTestOrder(id: '9002'),
        ],
        failing: {'9001'},
      );

      final state = await loxTestSync(
        server,
        writer: writer,
        store: store,
      ).sync();

      expect(writer.profiles, hasLength(1));
      expect(writer.profiles.values.single.orderId, '9002');
      expect(state.error, isNotNull);
    });

    test('reports a config the Core refuses, and keeps the profile', () async {
      final store = LoxManagedProfileStore();
      final writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      writer.writeError = const MessageException('bad config');

      final state = await loxTestSync(
        server,
        writer: writer,
        store: store,
      ).sync();

      expect(state.error, 'bad config');
      expect(state.managed, hasLength(1));
      expect(writer.deleted, isEmpty);
    });
  });

  group('a profile already on disk', () {
    late LoxManagedProfileStore store;
    late FakeLoxProfileWriter writer;
    late int id;

    setUp(() async {
      store = LoxManagedProfileStore();
      writer = FakeLoxProfileWriter();
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
      );
      await loxTestSync(server, writer: writer, store: store).sync();
      id = writer.profiles.keys.single;
    });

    test('is not downloaded again, but its traffic still moves', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
        traffic: '"upload":"5","total":"10"',
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      final subscription = writer.profiles[id]!.subscription;
      expect(subscription.bytes, isNull);
      expect(subscription.info.upload, 5);
      expect(utf8.decode(writer.files[id]!), loxTestProfile);
    });

    test('is replaced when the backend has a newer one', () async {
      serveLoxOrders(
        server: server,
        orders: [loxTestOrder(id: '9001')],
        profile: 'proxies: [] # new\n',
      );
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(utf8.decode(writer.files[id]!), 'proxies: [] # new\n');
    });

    test('is downloaded in full once its file is gone', () async {
      writer.files.remove(id);
      await loxTestSync(server, writer: writer, store: store).sync();

      expect(server.requests.last.json, isNot(contains('ifNoneMatch')));
      expect(utf8.decode(writer.files[id]!), loxTestProfile);
    });
  });

  test('an order past its expiry is over even while it reads active', () async {
    serveLoxOrders(
      server: server,
      orders: [
        loxTestOrder(
          id: '9001',
          usable: false,
          unusableReason: 'order_expired',
        ),
      ],
    );
    final writer = FakeLoxProfileWriter();
    final state = await loxTestSync(server, writer: writer).sync();

    expect(writer.profiles, isEmpty);
    expect(state.orders.single.status, LoxOrderStatus.expired);
  });

  test('the state carries the unread count and the announcements', () async {
    serveLoxOrders(
      server: server,
      orders: [],
      unreadMessages: 3,
      announcements: [
        '{"id":"1","title":"Old","publishedAt":"2026-01-01T00:00:00Z"}',
        '{"id":"2","title":"New","publishedAt":"2026-02-01T00:00:00Z"}',
      ],
    );
    final state = await loxTestSync(
      server,
      writer: FakeLoxProfileWriter(),
    ).sync();

    expect(state.unreadMessages, 3);
    expect(state.announcements.map((post) => post.title), ['New', 'Old']);
  });
}
