import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/mitm_fakes.dart';
import '../helpers/signed_out_lox.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  testWidgets('no navigation view carries a global key of its own', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );

    final items = navigation.getItems(openLogs: true);

    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
  });

  test('logs are listed only while they are recorded', () {
    List<PageLabel> listed({required bool openLogs}) => [
      for (final item in navigation.getItems(openLogs: openLogs))
        if (item.modes.isNotEmpty) item.label,
    ];

    expect(listed(openLogs: true), contains(PageLabel.logs));
    expect(listed(openLogs: false), isNot(contains(PageLabel.logs)));
  });

  for (final size in [const Size(400, 800), const Size(1200, 800)]) {
    testWidgets('showing the profiles opens one page over the account tab at '
        '${size.width.toInt()} dp', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      navigationPort = navigation;
      addTearDown(() => navigationPort = null);
      final container = ProviderContainer(
        overrides: [
          noMitmCertificate,
          ...signedOutLox,
          profilesProvider.overrideWith(TestProfiles.new),
          navigationItemsStateProvider.overrideWithValue(
            NavigationItemsState(
              value: [
                for (final item in navigation.getItems())
                  if (item.label == PageLabel.dashboard)
                    item.copyWith(builder: (_) => const SizedBox())
                  else
                    item,
              ],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = size;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: HomePage()),
        ),
      );
      await tester.pumpAndSettle();

      for (var i = 0; i < 2; i++) {
        container
            .read(currentPageLabelProvider.notifier)
            .toPage(PageLabel.account);
        navigation.showProfiles();
        await tester.pumpAndSettle();
        expect(find.byType(ProfilesView), findsOneWidget);
      }

      Navigator.of(tester.element(find.byType(ProfilesView))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ProfilesView), findsNothing);
      expect(find.byType(LoxAccountView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
