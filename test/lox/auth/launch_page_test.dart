import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/lox_order_fixtures.dart';
import '../../helpers/lox_test_server.dart';
import '../../helpers/test_profiles.dart';

final _session = LoxSession(
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  expiredAt: DateTime.utc(2099),
  refreshTokenExpiredAt: DateTime.utc(2099),
);

void main() {
  late LoxTestServer server;
  late InMemoryLoxTokenStore store;

  setUp(() async => server = await startLoxTestServer());

  Future<ProviderContainer> launch({
    LoxSession? session,
    List<Profile> profiles = const [],
  }) async {
    store = InMemoryLoxTokenStore(session);
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        loxTokenStoreProvider.overrideWithValue(store),
        loxApiClientProvider.overrideWith(
          (ref) => LoxApiClient(baseUrl: server.baseUrl),
        ),
      ],
    );
    addTearDown(container.dispose);
    await openLoxSignInOnLaunch(container);
    return container;
  }

  Future<void> signIn(ProviderContainer container) async {
    await store.write(_session);
    await container.read(loxAuthRepositoryProvider).restore();
    await pumpEventQueue();
  }

  test('nothing to connect through opens the sign-in form', () async {
    final container = await launch();

    expect(container.read(currentPageLabelProvider), PageLabel.account);
    expect(server.requests, isEmpty);

    await signIn(container);
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
  });

  test('a sign-in leaves someone who moved to another tab there', () async {
    final container = await launch();
    container.read(currentPageLabelProvider.notifier).toPage(PageLabel.plans);

    await signIn(container);

    expect(container.read(currentPageLabelProvider), PageLabel.plans);
  });

  test('a stored session opens the home page', () async {
    final container = await launch(session: _session);

    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
    expect(server.requests, isEmpty);
  });

  test('a profile of the user\'s own needs no sign-in', () async {
    final container = await launch(
      profiles: const [Profile(id: 1, autoUpdateDuration: Duration.zero)],
    );

    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
  });
}
