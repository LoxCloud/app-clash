import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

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

  group('a managed subscription fetch', () {
    test('reaches the server through a hostile global HttpOverrides', () async {
      final deadPort = await closedPort();
      HttpOverrides.global = _HostileHttpOverrides(deadPort);

      server.on((uri) => uri.path.startsWith('/api/v1/sub/clash/'), (
        request,
        _,
      ) {
        request.response.headers.set(
          'subscription-userinfo',
          'upload=1; download=2; total=3; expire=4070908800',
        );
        request.response.write('{"proxies":[]}');
      });

      final fetcher = LoxSubscriptionFetcher(
        client: LoxApiClient(baseUrl: server.baseUrl),
      );
      final subscription = await fetcher.fetch(
        Uri.parse('http://127.0.0.1:${server.port}/api/v1/sub/clash/1'),
      );

      expect(subscription.bytes, isNotEmpty);
      expect(subscription.info.total, 3);
      expect(subscription.info.upload, 1);
      expect(server.requests, hasLength(1));
    });

    test('reads the Subscription-Userinfo header into the model', () async {
      server.on((uri) => true, (request, _) {
        request.response.headers.set(
          'subscription-userinfo',
          'upload=1073741824; download=2147483648; '
              'total=10737418240; expire=4070908800',
        );
        request.response.write('proxies: []');
      });
      final fetcher = LoxSubscriptionFetcher(
        client: LoxApiClient(baseUrl: server.baseUrl),
      );

      final subscription = await fetcher.fetch(
        Uri.parse('http://127.0.0.1:${server.port}/sub'),
      );

      expect(subscription.info.upload, 1073741824);
      expect(subscription.info.download, 2147483648);
      expect(subscription.info.total, 10737418240);
      expect(subscription.remaining, 7516192768);
      expect(subscription.expiresAt, isNotNull);
    });

    test('falls back to the proxy when the direct connection fails', () async {
      final deadPort = await closedPort();
      // The subscription lives behind the proxy: the direct attempt goes to a
      // closed port, the fallback goes through the test server as a proxy.
      final fetcher = LoxSubscriptionFetcher(
        client: LoxApiClient(
          baseUrl: Uri.parse('http://127.0.0.1:$deadPort'),
          proxyResolver: () =>
              LoxProxyTarget(host: '127.0.0.1', port: server.port),
        ),
      );
      server.on((uri) => true, (request, _) {
        request.response.headers.set('subscription-userinfo', 'total=9');
        request.response.write('{"proxies":[]}');
      });

      final subscription = await fetcher.fetch(
        Uri.parse('http://127.0.0.1:$deadPort/api/v1/sub/clash/1'),
      );

      expect(subscription.info.total, 9);
      expect(
        server.requests.single.wentThroughProxy,
        isTrue,
        reason: 'the fallback went through the proxy, not around it',
      );
    });

    test('does not fall back when the server answers an error', () async {
      server.on((uri) => true, (request, _) {
        request.response.statusCode = 403;
        request.response.write('forbidden');
      });
      var proxyAsked = false;
      final fetcher = LoxSubscriptionFetcher(
        client: LoxApiClient(
          baseUrl: server.baseUrl,
          proxyResolver: () {
            proxyAsked = true;
            return const LoxProxyTarget(host: '127.0.0.1', port: 1);
          },
        ),
      );

      await expectLater(
        fetcher.fetch(Uri.parse('http://127.0.0.1:${server.port}/sub')),
        throwsA(isA<LoxRpcException>()),
      );
      expect(proxyAsked, isFalse);
      expect(server.requests, hasLength(1));
    });

    test('reports a subscription that cannot be reached at all', () async {
      final deadPort = await closedPort();
      final fetcher = LoxSubscriptionFetcher(
        client: LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:$deadPort')),
      );

      await expectLater(
        fetcher.fetch(Uri.parse('http://127.0.0.1:$deadPort/sub')),
        throwsA(
          isA<LoxRpcException>().having(
            (e) => e.isTransportFailure,
            'transport',
            isTrue,
          ),
        ),
      );
    });

    test(
      'an empty Subscription-Userinfo reads as zeroes, not a failure',
      () async {
        server.on(
          (uri) => true,
          (request, _) => request.response.write('proxies: []'),
        );
        final fetcher = LoxSubscriptionFetcher(
          client: LoxApiClient(baseUrl: server.baseUrl),
        );

        final subscription = await fetcher.fetch(
          Uri.parse('http://127.0.0.1:${server.port}/sub'),
        );

        expect(subscription.info.total, 0);
        expect(subscription.remaining, isNull);
        expect(subscription.expiresAt, isNull);
      },
    );
  });
}
