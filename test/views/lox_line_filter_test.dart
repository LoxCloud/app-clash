import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/proxies/card.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/context_menu.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  Future<void> clearPreferences() {
    SharedPreferences.setMockInitialValues({});
    return preferences.rebind();
  }

  setUp(clearPreferences);
  tearDown(clearPreferences);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Map<String, LoxLine> lines = const {},
  }) async {
    tester.view.physicalSize = const Size(500, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final profile = Profile.normal().copyWith(
      currentGroupName: 'Proxy',
      unfoldSet: {'Proxy'},
    );
    const group = Group(
      name: 'Proxy',
      type: GroupType.Selector,
      hidden: false,
      all: [
        Proxy(name: 'Node A', type: 'Vmess'),
        Proxy(name: 'Node B', type: 'Trojan'),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        ...loxLineOverrides,
        initProvider.overrideWithBuild((_, _) => true),
        proxiesStyleSettingProvider.overrideWithBuild(
          (_, _) => const ProxiesStyleProps(type: ProxiesType.list),
        ),
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        currentGroupsStateProvider.overrideWithValue(
          const GroupsState(value: [group]),
        ),
        groupsProvider.overrideWithValue(const [group]),
        loxLinesProvider.overrideWithBuild((_, _) => {profile.id: lines}),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesView()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('a line says where it leads and what it costs', (tester) async {
    await pump(
      tester,
      lines: const {
        'Node A': LoxLine(region: 'HK', rate: 0.5, isRelay: true),
        'Node B': LoxLine(region: 'JP'),
      },
    );

    expect(find.text('Hong Kong · 0.5x · Relay · Vmess'), findsOneWidget);
    expect(find.text('Japan · 1x · Trojan'), findsOneWidget);
  });

  testWidgets('choosing a region hides the other lines', (tester) async {
    await pump(
      tester,
      lines: const {
        'Node A': LoxLine(region: 'HK'),
        'Node B': LoxLine(region: 'JP'),
      },
    );
    expect(find.byType(ProxyCard), findsNWidgets(2));

    await tester.tap(find.byTooltip('Filter lines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Japan (1)'));
    await tester.pumpAndSettle();

    expect(find.byType(ProxyCard), findsOneWidget);
    expect(find.text('Japan · 1x · Trojan'), findsOneWidget);

    await tester.tap(find.byTooltip('Filter lines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All lines'));
    await tester.pumpAndSettle();
    expect(find.byType(ProxyCard), findsNWidgets(2));
  });

  testWidgets('a profile of the user\'s own looks as before', (tester) async {
    await pump(tester);

    expect(find.byTooltip('Filter lines'), findsNothing);
    expect(find.text('Vmess'), findsOneWidget);
  });

  testWidgets('a line can be made a favorite from its menu', (tester) async {
    final container = await pump(
      tester,
      lines: const {'Node A': LoxLine(region: 'HK')},
    );
    await rightClick(tester, find.text('Hong Kong · 1x · Vmess'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorite'));
    await tester.pumpAndSettle();

    expect(container.read(loxCurrentFavoritesProvider), {'Node A'});
    expect(find.byTooltip('Filter lines'), findsOneWidget);
  });
}
