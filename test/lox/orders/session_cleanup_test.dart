import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_lox_writer.dart';
import '../../helpers/lox_test_server.dart';

/// The cleanup has to run for a session that ends, however it ends.
///
/// The bug this covers: the hook used to be registered lazily from
/// `loxOrderSyncProvider`, which nothing read until the account page was opened
/// and "Refresh plans" was pressed. A plain logout after a restart therefore
/// deleted nothing — leaving managed profiles, their mapping, and possibly a
/// running tunnel behind.
///
/// These tests build a real `ProviderContainer` and deliberately never read
/// `loxOrderSyncProvider` themselves.
void main() {
  late LoxTestServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await preferences.rebind();
    server = await LoxTestServer.start();
  });

  tearDown(() => server.close());

  /// A container wired the way `bootstrap` wires it, over a fake writer.
  Future<({ProviderContainer container, FakeLoxProfileWriter writer})> boot({
    required List<LoxManagedProfile> existing,
    LoxSession? session,
  }) async {
    final writer = FakeLoxProfileWriter();
    final store = LoxManagedProfileStore();
    if (existing.isNotEmpty) await store.write(existing);

    final container = ProviderContainer(
      overrides: [
        loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore(session)),
        // Watches the base URL the way the real provider does, so changing it
        // rebuilds this and everything above it — which is the behaviour the
        // runtime-switch tests are about. Requests still go to the test server.
        loxApiClientProvider.overrideWith((ref) {
          ref.watch(loxApiBaseUrlProvider);
          return LoxApiClient(baseUrl: server.baseUrl);
        }),
        loxProfileWriterProvider.overrideWithValue(writer),
        loxManagedProfileStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    // What bootstrap does, before any session can end.
    installLoxSessionCleanup(container);
    return (container: container, writer: writer);
  }

  LoxSession session() => LoxSession(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiredAt: DateTime.utc(2099),
    refreshTokenExpiredAt: DateTime.utc(2099),
  );

  group('a new container that logs out directly', () {
    test('deletes the managed profiles it inherited', () async {
      final managed = [
        const LoxManagedProfile(orderId: '9001', profileId: 100),
        const LoxManagedProfile(orderId: '9002', profileId: 101),
      ];
      final booted = await boot(existing: managed, session: session());
      // The profiles exist in FlClash, and one external profile the user made.
      booted.writer.profiles[100] = _draft('9001');
      booted.writer.profiles[101] = _draft('9002');
      final external = booted.writer.seed(orderId: 'x', label: 'Mine');

      // No read of loxOrderSyncProvider before this line.
      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(booted.writer.deleted.toSet(), {100, 101});
      expect(booted.writer.profiles.keys, [
        external,
      ], reason: 'the hand-imported profile survives');
      expect(
        await booted.container.read(loxManagedProfileStoreProvider).read(),
        isEmpty,
      );
    });

    test('stops a proxy running a managed profile first', () async {
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: session(),
      );
      booted.writer.profiles[100] = _draft('9001');
      booted.writer.selectedProfileId = 100;
      booted.writer.proxyRunning = true;

      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(booted.writer.stoppedFor, [100]);
      expect(booted.writer.deleted, contains(100));
    });

    test('clears the order state too', () async {
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: session(),
      );
      // A previous account's orders, as a sync would have left them. Written
      // through the notifier rather than by syncing, because a real request
      // cannot complete in a plain test's zone without a server.
      booted.container
          .read(loxOrderStateProvider.notifier)
          .seedForTest(
            LoxOrderState(
              orders: [
                LoxOrder(
                  id: '9001',
                  status: LoxOrderStatus.active,
                  expireTime: DateTime.utc(2099),
                ),
              ],
            ),
          );
      expect(
        booted.container.read(loxOrderStateProvider).orders,
        isNotEmpty,
        reason: 'the test needs a non-empty state to prove it is cleared',
      );

      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(
        booted.container.read(loxOrderStateProvider).orders,
        isEmpty,
        reason: 'the previous account plans must not survive a logout',
      );
    });
  });

  group('a new container whose session dies during restore', () {
    test('cleans up when the refresh token is refused', () async {
      server.on((uri) => uri.path.endsWith('/RefreshToken'), (request, _) {
        request.response.statusCode = 400;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"invalid_argument",'
          '"message":"invalid or expired refresh token"}',
        );
      });
      // An access token that is already expired forces the refresh on restore.
      final expired = LoxSession(
        accessToken: 'stale',
        refreshToken: 'refresh-1',
        expiredAt: DateTime.utc(2000),
        refreshTokenExpiredAt: DateTime.utc(2099),
      );
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: expired,
      );
      booted.writer.profiles[100] = _draft('9001');
      final external = booted.writer.seed(orderId: 'x', label: 'Mine');

      final user = await booted.container
          .read(loxAuthRepositoryProvider)
          .restore();

      expect(user, isNull);
      expect(
        booted.container.read(loxAuthRepositoryProvider).isLoggedIn,
        isFalse,
      );
      expect(booted.writer.deleted, contains(100));
      expect(booted.writer.profiles.keys, [external]);
      expect(
        await booted.container.read(loxManagedProfileStoreProvider).read(),
        isEmpty,
      );
    });

    test('cleans up when restore finds an expired refresh token', () async {
      final bothExpired = LoxSession(
        accessToken: 'stale',
        refreshToken: 'stale',
        expiredAt: DateTime.utc(2000),
        refreshTokenExpiredAt: DateTime.utc(2000),
      );
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: bothExpired,
      );
      booted.writer.profiles[100] = _draft('9001');

      await booted.container.read(loxAuthRepositoryProvider).restore();

      expect(booted.writer.deleted, contains(100));
    });
  });

  group('switching the API base URL at runtime', () {
    test('a logout still cleans up after the repository is rebuilt', () async {
      // The account page can change the API address, which disposes
      // loxApiClientProvider and rebuilds everything above it. The cleanup must
      // survive that: the hook used to be registered once, so the rebuilt
      // repository had none and a logout deleted nothing.
      final booted = await boot(
        existing: [
          const LoxManagedProfile(orderId: '9001', profileId: 100),
          const LoxManagedProfile(orderId: '9002', profileId: 101),
        ],
        session: session(),
      );
      booted.writer.profiles[100] = _draft('9001');
      booted.writer.profiles[101] = _draft('9002');
      final external = booted.writer.seed(orderId: 'x', label: 'Mine');
      // The tunnel runs on one of the managed profiles, which is the case that
      // has to stop the proxy before deleting the config it reads.
      booted.writer.selectedProfileId = 100;
      booted.writer.proxyRunning = true;
      booted.container
          .read(loxOrderStateProvider.notifier)
          .seedForTest(
            const LoxOrderState(
              orders: [LoxOrder(id: '9001', status: LoxOrderStatus.active)],
            ),
          );

      final before = booted.container.read(loxAuthRepositoryProvider);
      // What "Save address" does.
      await booted.container
          .read(loxApiBaseUrlProvider.notifier)
          .set('https://staging.example.test');
      final after = booted.container.read(loxAuthRepositoryProvider);
      expect(
        identical(before, after),
        isFalse,
        reason: 'the base URL change rebuilt the repository',
      );

      await after.logout();

      expect(booted.writer.stoppedFor, isNotEmpty);
      expect(booted.writer.deleted.toSet(), {100, 101});
      expect(booted.writer.profiles.keys, [external]);
      expect(
        await booted.container.read(loxManagedProfileStoreProvider).read(),
        isEmpty,
      );
      expect(
        booted.container.read(loxOrderStateProvider).orders,
        isEmpty,
        reason: 'the order state was non-empty before the logout',
      );
    });

    test('the cleanup runs once per logout, not once per rebuild', () async {
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: session(),
      );
      booted.writer.profiles[100] = _draft('9001');

      await booted.container
          .read(loxApiBaseUrlProvider.notifier)
          .set('https://staging.example.test');

      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(
        booted.writer.deleted.where((id) => id == 100),
        hasLength(1),
        reason: 'a rebuilt repository must not stack a second hook',
      );
    });
  });

  group('installing the cleanup', () {
    test('is idempotent', () async {
      final booted = await boot(
        existing: [const LoxManagedProfile(orderId: '9001', profileId: 100)],
        session: session(),
      );
      booted.writer.profiles[100] = _draft('9001');

      installLoxSessionCleanup(booted.container);
      installLoxSessionCleanup(booted.container);
      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(
        booted.writer.deleted.where((id) => id == 100),
        hasLength(1),
        reason: 'a second registration must not delete twice',
      );
    });

    test('does nothing when there is no managed profile', () async {
      final booted = await boot(existing: [], session: session());
      final external = booted.writer.seed(orderId: 'x', label: 'Mine');

      await booted.container.read(loxAuthRepositoryProvider).logout();

      expect(booted.writer.deleted, isEmpty);
      expect(booted.writer.profiles.keys, [external]);
    });
  });
}

LoxProfileDraft _draft(String orderId) => LoxProfileDraft(
  orderId: orderId,
  label: 'LoxCloud #$orderId',
  url: Uri.parse('https://sub.test/api/v1/sub/clash/$orderId'),
  subscription: LoxSubscription(
    bytes: Uint8List(0),
    info: const SubscriptionInfo(),
  ),
);
