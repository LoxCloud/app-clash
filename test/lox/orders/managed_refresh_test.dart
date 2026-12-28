import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';
import '../../helpers/test_profiles.dart';

/// A global override that would send everything to a dead port.
final class _HostileHttpOverrides extends HttpOverrides {
  _HostileHttpOverrides(this.deadPort);

  final int deadPort;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'PROXY 127.0.0.1:$deadPort';
    return client;
  }
}

/// FlClash's own profile refresh — the Profiles page button and the scheduled
/// auto-update — must not go through the Core's proxy for a managed profile.
///
/// `ProfilesAction._refresh` delegates to `managedSubscriptionPort`, which the
/// app binds to the LoxCloud DIRECT-first transport. This covers the port's own
/// behaviour; `test/providers/profiles_action_test.dart` covers the branch that
/// chooses it.
void main() {
  late LoxTestServer server;

  setUp(() async {
    // The managed-profile table lives in shared_preferences; without a backing
    // store every write is silently dropped.
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() async {
    HttpOverrides.global = null;
    await server.close();
  });

  Future<({ManagedSubscriptionPort port, ProviderContainer container})> bind({
    Uri? baseUrl,
    LoxSession? session,
    FakeLoxProfileWriter? writer,
  }) async {
    final store = LoxManagedProfileStore();
    await store.write([
      const LoxManagedProfile(orderId: '9001', profileId: 100),
    ]);
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(const [])),
        loxManagedProfileStoreProvider.overrideWithValue(store),
        loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore(session)),
        loxProfileWriterProvider.overrideWithValue(
          writer ?? FakeLoxProfileWriter(),
        ),
        // Watches the base URL as the real one does, so switching it rebuilds
        // the client and the port above it.
        loxApiClientProvider.overrideWith((ref) {
          ref.watch(loxApiBaseUrlProvider);
          return LoxApiClient(baseUrl: baseUrl ?? server.baseUrl);
        }),
      ],
    );
    addTearDown(() => managedSubscriptionPort = null);
    addTearDown(container.dispose);
    installLoxSessionCleanup(container);
    return (port: managedSubscriptionPort!, container: container);
  }

  test('the port fetches a managed subscription DIRECT through a hostile '
      'HttpOverrides', () async {
    HttpOverrides.global = _HostileHttpOverrides(await closedPort());
    serveLoxOrders(server: server, orders: []);

    final fetched = await (await bind()).port.fetch(100);

    expect(fetched.bytes, isNotEmpty);
    expect(fetched.info.total, 10737418240);
    expect(server.requests.single.json['orderId'], '9001');
  });

  test('the port has no bytes for a config that is current', () async {
    serveLoxOrders(server: server, orders: []);
    final writer = FakeLoxProfileWriter();
    writer.files[100] = utf8.encode(loxTestProfile);

    final bound = await bind(writer: writer);
    final fetched = await bound.port.fetch(100);

    expect(fetched.bytes, isNull);
    expect(bound.container.read(loxLinesProvider)[100], {
      'HK 1': const LoxLine(region: 'HK'),
    });
    expect(fetched.info.total, 10737418240);
  });

  test('the port restores a stored session nothing has loaded yet', () async {
    serveLoxOrders(server: server, orders: [], requireBearer: 'access-1');
    server.on((uri) => uri.path.endsWith('/GetMe'), (request, _) {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"user":{"id":"1"}}');
    });
    final bound = await bind(
      session: LoxSession(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        expiredAt: DateTime.utc(2099),
        refreshTokenExpiredAt: DateTime.utc(2099),
      ),
    );

    final fetched = await bound.port.fetch(100);

    expect(fetched.bytes, isNotEmpty);
  });

  test('the port says which profiles it manages', () async {
    final port = (await bind()).port;

    expect(await port.isManaged(100), isTrue);
    expect(
      await port.isManaged(200),
      isFalse,
      reason: 'a hand-imported profile keeps the plain refresh path',
    );
  });

  test('a managed subscription that cannot be reached reports it', () async {
    final deadPort = await closedPort();
    final bound = await bind(baseUrl: Uri.parse('http://127.0.0.1:$deadPort'));

    await expectLater(bound.port.fetch(100), throwsA(isA<LoxRpcException>()));
  });

  group('after the API base URL changes at runtime', () {
    test(
      'the global port still fetches, rather than using a closed client',
      () async {
        // Changing the API address disposes loxApiClientProvider, which closes
        // its Dio and adapter. The global port used to keep pointing at that dead
        // instance, so every managed refresh threw a StateError until a restart.
        serveLoxOrders(server: server, orders: []);
        final (port: before, :container) = await bind();

        await container
            .read(loxApiBaseUrlProvider.notifier)
            .set('https://staging.example.test');
        // A provider rebuilds lazily, so read it before looking at the global
        // the listener writes.
        container.read(loxManagedSubscriptionPortProvider);

        final after = managedSubscriptionPort;
        expect(
          identical(before, after),
          isFalse,
          reason: 'the port was re-bound to the rebuilt client',
        );

        expect((await after!.fetch(100)).bytes, isNotEmpty);
      },
    );

    test('the port is cleared when its provider goes away', () async {
      final container = ProviderContainer(
        overrides: [
          loxApiClientProvider.overrideWith(
            (ref) => LoxApiClient(baseUrl: server.baseUrl),
          ),
        ],
      );
      addTearDown(() => managedSubscriptionPort = null);
      installLoxSessionCleanup(container);
      expect(managedSubscriptionPort, isNotNull);

      container.dispose();

      expect(
        managedSubscriptionPort,
        isNull,
        reason: 'a disposed port must not be reachable through the global',
      );
    });
  });
}
