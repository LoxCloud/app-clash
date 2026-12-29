import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/widgets/current_outbound_toggle.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  Future<ProviderContainer> pump(
    WidgetTester tester, {
    LoxPlanStatus? status,
    LoxClientConfig config = const LoxClientConfig(),
    LoxClientUpdate? update,
    Profile? profile,
    Widget child = const LoxPlanStrip(),
  }) async {
    final container = ProviderContainer(
      overrides: [
        loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
        profilesProvider.overrideWith(() => TestProfiles([?profile])),
        loxSessionRestoreProvider.overrideWith((ref) {}),
        if (profile != null)
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        loxPlanStatusProvider.overrideWithValue(status),
        loxClientConfigProvider.overrideWith((ref) => config),
        loxClientUpdateProvider.overrideWith((ref) => update),
        groupsProvider.overrideWithBuild(
          (_, _) => const [
            Group(
              name: 'Proxy',
              type: GroupType.Selector,
              hidden: false,
              now: 'HK 01',
              all: [Proxy(name: 'HK 01', type: 'Trojan')],
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: HostScaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  final active = LoxPlanStatus(
    LoxPlanPhase.active,
    label: 'Pro',
    traffic: LoxTrafficSummary.of(
      const LoxOrder(
        id: '1',
        status: LoxOrderStatus.active,
        download: 1024,
        total: 4096,
      ),
    ),
    expiry: LoxExpirySummary.of(
      const LoxOrder(id: '1', status: LoxOrderStatus.active),
      now: DateTime(2026),
    ),
  );

  testWidgets('shows the plan in use and what is left of it', (tester) async {
    final container = await pump(tester, status: active);

    expect(find.text('Pro'), findsOneWidget);
    expect(
      find.text('3KB of 4KB left across all devices · No expiry'),
      findsOneWidget,
    );
    await tester.tap(find.text('Pro'));
    expect(container.read(currentPageLabelProvider), PageLabel.plans);
  });

  testWidgets('names a profile of the user\'s own and offers the others', (
    tester,
  ) async {
    await pump(
      tester,
      profile: Profile.normal(label: 'Office').copyWith(
        subscriptionInfo: const SubscriptionInfo(download: 1024, total: 4096),
      ),
    );

    expect(find.text('Office'), findsOneWidget);
    expect(find.text('Your own profile · 1KB / 4KB'), findsOneWidget);
  });

  testWidgets('keeps the profile in use above the plan it could use', (
    tester,
  ) async {
    await pump(
      tester,
      profile: Profile.normal(label: 'Office'),
      status: const LoxPlanStatus(
        LoxPlanPhase.unselected,
        label: 'Pro',
        profileId: 7,
      ),
    );

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Office'), lessThan(top('Use Pro')));
  });

  testWidgets('is empty when there is nothing to say', (tester) async {
    await pump(tester);

    expect(tester.getSize(find.byType(LoxPlanStrip)), Size.zero);
  });

  testWidgets('offers the plan over a profile of the user\'s own', (
    tester,
  ) async {
    final container = await pump(
      tester,
      status: const LoxPlanStatus(
        LoxPlanPhase.unselected,
        label: 'Pro',
        profileId: 7,
      ),
    );

    container.listen(currentProfileIdProvider, (_, _) {});
    await tester.tap(find.text('Use Pro'));

    expect(container.read(currentProfileIdProvider), 7);
  });

  testWidgets('puts maintenance and a required update above the plan', (
    tester,
  ) async {
    await pump(
      tester,
      status: active,
      config: const LoxClientConfig(
        maintenance: true,
        maintenanceMessage: 'Back at 9',
      ),
      update: const LoxClientUpdate(version: '2.0.0', forced: true),
    );

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.text('Back at 9'), findsOneWidget);
    expect(top('Update required'), lessThan(top('Back at 9')));
    expect(top('Back at 9'), lessThan(top('Pro')));
  });

  testWidgets('leaves an update nobody has to take to the account tab', (
    tester,
  ) async {
    await pump(
      tester,
      update: const LoxClientUpdate(version: '2.0.0', forced: false),
    );

    expect(find.textContaining('2.0.0'), findsNothing);
  });

  testWidgets('the start button leads to signing in without a profile', (
    tester,
  ) async {
    final container = await pump(
      tester,
      child: const OutboundStartToggle(
        size: 88,
        running: false,
        suspended: false,
      ),
    );

    await tester.tap(find.byType(OutboundStartToggle));
    await tester.pump();

    expect(container.read(currentPageLabelProvider), PageLabel.account);
    expect(container.read(isStartProvider), isFalse);
  });
}
