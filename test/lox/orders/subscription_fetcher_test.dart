import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';

/// A global override that would send everything to a port nothing listens on:
/// `FlClashHttpOverrides` in its worst state, with a dead node behind it.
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

void main() {
  late LoxTestServer server;

  setUp(() async {
    server = await LoxTestServer.start();
  });

  tearDown(() async {
    HttpOverrides.global = null;
    await server.close();
  });

  LoxSubscriptionFetcher fetcher({Uri? baseUrl, LoxProxyResolver? proxy}) =>
      LoxSubscriptionFetcher(
        client: LoxApiClient(
          baseUrl: baseUrl ?? server.baseUrl,
          proxyResolver: proxy,
        ),
      );

  group('a managed subscription fetch', () {
    test('reaches the server through a hostile global HttpOverrides', () async {
      HttpOverrides.global = _HostileHttpOverrides(await closedPort());
      serveLoxOrders(server: server, orders: []);

      final subscription = await fetcher().fetch('1');

      expect(utf8.decode(subscription.bytes!), loxTestProfile);
      expect(server.requests, hasLength(1));
    });

    test('reads the traffic and expiry into the model', () async {
      serveLoxOrders(server: server, orders: []);

      final subscription = await fetcher().fetch('1');

      expect(subscription.info.upload, 1073741824);
      expect(subscription.info.download, 2147483648);
      expect(subscription.info.total, 10737418240);
      expect(subscription.remaining, 7516192768);
      expect(subscription.expiresAt, isNotNull);
    });

    test('names a held profile by the hash the backend uses', () {
      expect(
        loxProfileEtag(utf8.encode('abc')),
        '"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"',
      );
    });

    test('has no bytes when the held profile is current', () async {
      serveLoxOrders(server: server, orders: []);

      final subscription = await fetcher().fetch(
        '1',
        held: utf8.encode(loxTestProfile),
      );

      expect(subscription.bytes, isNull);
      expect(subscription.info.total, 10737418240);
    });

    test('refuses an empty profile rather than saving it', () async {
      server.json({'etag': '"x"'});

      await expectLater(fetcher().fetch('1'), throwsA(isA<LoxRpcException>()));
    });

    test('falls back to the proxy when the direct connection fails', () async {
      final deadPort = await closedPort();
      serveLoxOrders(server: server, orders: []);

      final subscription = await fetcher(
        baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
        proxy: () => LoxProxyTarget(host: '127.0.0.1', port: server.port),
      ).fetch('1');

      expect(subscription.bytes, isNotEmpty);
      expect(
        server.requests.single.wentThroughProxy,
        isTrue,
        reason: 'the fallback went through the proxy, not around it',
      );
    });

    test('does not fall back when the server answers an error', () async {
      serveLoxOrders(server: server, orders: [], failing: {'1'});
      var proxyAsked = false;

      await expectLater(
        fetcher(
          proxy: () {
            proxyAsked = true;
            return const LoxProxyTarget(host: '127.0.0.1', port: 1);
          },
        ).fetch('1'),
        throwsA(isA<LoxRpcException>()),
      );
      expect(proxyAsked, isFalse);
      expect(server.requests, hasLength(1));
    });

    test('reports a subscription that cannot be reached at all', () async {
      final deadPort = await closedPort();

      await expectLater(
        fetcher(baseUrl: Uri.parse('http://127.0.0.1:$deadPort')).fetch('1'),
        throwsA(
          isA<LoxRpcException>().having(
            (e) => e.isTransportFailure,
            'transport',
            isTrue,
          ),
        ),
      );
    });
  });
}
