import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/lox_test_server.dart';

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
/// behaviour; the `ProfilesAction` branch that chooses it is exercised by the
/// full suite, and the choice is a single `isManaged` check.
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

  test('the port fetches a managed subscription DIRECT through a hostile '
      'HttpOverrides', () async {
    final deadPort = await closedPort();
    HttpOverrides.global = _HostileHttpOverrides(deadPort);
    server.on((uri) => uri.path.startsWith('/api/v1/sub/clash/'), (request, _) {
      request.response.headers.set(
        'subscription-userinfo',
        'upload=1; download=2; total=100; expire=4070908800',
      );
      request.response.write('{"proxies":[]}');
    });
    final store = LoxManagedProfileStore();
    await store.write([
      const LoxManagedProfile(orderId: '9001', profileId: 100),
    ]);
    final fetcher = LoxSubscriptionFetcher(
      client: LoxApiClient(baseUrl: server.baseUrl),
    );

    final fetched = await fetcher.fetch(
      Uri.parse('http://127.0.0.1:${server.port}/api/v1/sub/clash/9001'),
    );

    expect(fetched.bytes, isNotEmpty);
    expect(fetched.info.total, 100);
    expect(server.requests, hasLength(1));
    expect(
      await store.isManaged(100),
      isTrue,
      reason: 'this is what makes ProfilesAction take the managed branch',
    );
  });

  test('the port says which profiles it manages', () async {
    final store = LoxManagedProfileStore();
    await store.write([
      const LoxManagedProfile(orderId: '9001', profileId: 100),
    ]);
    final port = _Port(store: store, fetcher: _fetcher(server));

    expect(await port.isManaged(100), isTrue);
    expect(
      await port.isManaged(200),
      isFalse,
      reason: 'a hand-imported profile keeps the plain refresh path',
    );
  });

  test('a managed subscription that cannot be reached reports it', () async {
    final deadPort = await closedPort();
    final port = _Port(
      store: LoxManagedProfileStore(),
      fetcher: LoxSubscriptionFetcher(
        client: LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:$deadPort')),
      ),
    );

    await expectLater(
      port.fetch(Uri.parse('http://127.0.0.1:$deadPort/sub')),
      throwsA(isA<LoxRpcException>()),
    );
  });
}

LoxSubscriptionFetcher _fetcher(LoxTestServer server) =>
    LoxSubscriptionFetcher(client: LoxApiClient(baseUrl: server.baseUrl));

/// The same shape the app binds to `managedSubscriptionPort`.
final class _Port implements ManagedSubscriptionPort {
  const _Port({required this.store, required this.fetcher});

  final LoxManagedProfileStore store;
  final LoxSubscriptionFetcher fetcher;

  @override
  Future<bool> isManaged(int profileId) => store.isManaged(profileId);

  @override
  Future<({Uint8List bytes, SubscriptionInfo? info})> fetch(Uri url) async {
    final subscription = await fetcher.fetch(url);
    return (bytes: subscription.bytes, info: subscription.info);
  }
}
