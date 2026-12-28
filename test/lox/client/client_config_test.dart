import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/lox_test_server.dart';

void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
    globalState.packageInfo = PackageInfo(
      appName: 'LoxCloud',
      packageName: 'test',
      version: '1.2.3',
      buildNumber: '1',
    );
  });

  tearDown(() => server.close());

  ProviderContainer containerFor(Uri Function(Uri base) reach) {
    final container = ProviderContainer(
      overrides: [
        loxApiClientProvider.overrideWith((ref) {
          final client = LoxApiClient(
            baseUrl: reach(ref.watch(loxApiBaseUrlProvider)),
          );
          ref.onDispose(client.close);
          return client;
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('the client config', () {
    test('is read, and its endpoints are kept for the next launch', () async {
      server.json({
        'apiEndpoints': [
          {'name': 'a', 'endpoint': 'https://a.test', 'weight': 2},
          {'name': 'plain', 'endpoint': 'http://b.test'},
        ],
        'dashUrl': 'https://panel.test',
        'maintenance': true,
        'maintenanceMessage': 'Back at 9',
        'features': {'payment': true, 'ticket': false},
      });
      final container = containerFor((_) => server.baseUrl);

      final config = await container.read(loxClientConfigProvider.future);

      expect(config.maintenance, isTrue);
      expect(config.maintenanceMessage, 'Back at 9');
      expect(config.allows('payment'), isTrue);
      expect(config.allows('ticket'), isFalse);
      expect(config.allows('unheard-of'), isTrue);
      expect(await readLoxApiEndpoints(), [Uri.parse('https://a.test')]);
      expect(
        container.read(loxWebBaseUrlProvider),
        Uri.parse('https://panel.test'),
      );
    });

    test('a server error hides nothing and keeps the address', () async {
      server.json({'code': 'internal'}, status: 500);
      final container = containerFor((_) => server.baseUrl);

      final config = await container.read(loxClientConfigProvider.future);

      expect(config.allows('payment'), isTrue);
      expect(config.maintenance, isFalse);
      expect(
        container.read(loxApiBaseUrlProvider),
        Uri.parse(defaultApiBaseUrl),
      );
    });
  });

  group('an address that cannot be reached', () {
    final backup = Uri.parse('https://backup.test');

    setUp(() => preferences.setLoxApiEndpoints('["$backup"]'));

    test('gives way to a published one', () async {
      server.json({});
      final dead = Uri.parse('http://127.0.0.1:${await closedPort()}');
      final container = containerFor(
        (base) => base == backup ? server.baseUrl : dead,
      );
      container.listen(loxClientConfigProvider, (_, _) {});

      await container.read(loxClientConfigProvider.future);
      await pumpEventQueue();
      await container.read(loxClientConfigProvider.future);

      expect(container.read(loxApiBaseUrlProvider), backup);
      expect(server.requests, hasLength(1));
    });

    test('comes back once every published one has failed too', () async {
      final container = containerFor((_) => server.baseUrl);
      final address = container.read(loxApiBaseUrlProvider.notifier);

      await address.failOver();
      expect(container.read(loxApiBaseUrlProvider), backup);
      await address.failOver();
      expect(
        container.read(loxApiBaseUrlProvider),
        Uri.parse(defaultApiBaseUrl),
      );
    });

    test('stays when the user chose it', () async {
      final container = containerFor((_) => server.baseUrl);
      final address = container.read(loxApiBaseUrlProvider.notifier);
      await address.set('https://mine.test');

      await address.failOver();

      expect(
        container.read(loxApiBaseUrlProvider),
        Uri.parse('https://mine.test'),
      );
    });
  });

  group('the update check', () {
    test('sends this build and reads the answer', () async {
      server.json({
        'hasUpdate': true,
        'forceUpdate': true,
        'latestVersion': '1.4.0',
        'downloadUrls': ['http://plain.test/a', 'https://dl.test/a.dmg'],
      });
      final container = containerFor((_) => server.baseUrl);

      final update = await container.read(loxClientUpdateProvider.future);

      expect(server.requests.single.json, {
        'platform': Platform.operatingSystem,
        'arch': loxArchOf(Abi.current()),
        'currentVersion': '1.2.3',
      });
      expect(update?.version, '1.4.0');
      expect(update?.forced, isTrue);
      expect(update?.url, Uri.parse('https://dl.test/a.dmg'));
    });

    test('a platform with no release is up to date', () async {
      server.json({'code': 'not_found'}, status: 404);
      final container = containerFor((_) => server.baseUrl);

      expect(await container.read(loxClientUpdateProvider.future), isNull);
    });

    test('any other failure is one', () async {
      server.json({'code': 'internal'}, status: 500);
      final container = containerFor((_) => server.baseUrl);

      await expectLater(
        container.read(loxClientUpdateProvider.future),
        throwsA(isA<LoxRpcException>()),
      );
    });
  });
}
