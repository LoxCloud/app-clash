import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/manager/theme_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';


void main() {
  testWidgets(
    'a launch without a session opens on the sign-in form and gives way to '
    'the dashboard once someone signs in',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          navigationItemsStateProvider.overrideWithValue(
            NavigationItemsState(
              value: [
                NavigationItem(
                  glyph: AppGlyphs.dashboard,
                  label: PageLabel.dashboard,
                  builder: (_) => const Text('the dashboard'),
                ),
              ],
            ),
          ),
          loxSignedInProvider.overrideWithBuild((_, _) => false),
          loxNewsStateProvider.overrideWith(
            () => _StaticNewsState(const LoxNewsState(loaded: true)),
          ),
          loxApiClientProvider.overrideWith(
            (ref) => LoxApiClient(baseUrl: Uri.parse('http://127.0.0.1:9')),
          ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = const Size(1200, 800);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const _ThemeManagedTestApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Email'), findsOneWidget);
      expect(find.text('the dashboard'), findsNothing);

      container.read(loxSignedInProvider.notifier).state = true;
      await tester.pumpAndSettle();

      expect(find.text('Email'), findsNothing);
      expect(find.text('the dashboard'), findsOneWidget);
    },
  );

  testWidgets('a host that never ran the launch gate keeps its page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        navigationItemsStateProvider.overrideWithValue(
          NavigationItemsState(
            value: [
              NavigationItem(
                glyph: AppGlyphs.dashboard,
                label: PageLabel.dashboard,
                builder: (_) => const Text('the dashboard'),
              ),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1200, 800);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const _ThemeManagedTestApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      container.read(loxSignedInProvider),
      isNull,
      reason: 'only bootstrap.init answers the gate',
    );
    expect(find.text('the dashboard'), findsOneWidget);
  });
}

/// A news section that never asks the backend, so a page that shows it needs
/// neither package info nor a socket.
class _StaticNewsState extends LoxNewsController {
  _StaticNewsState(this.seeded);

  final LoxNewsState seeded;

  @override
  LoxNewsState build() => seeded;
}

class _ThemeManagedTestApp extends StatelessWidget {
  const _ThemeManagedTestApp();

  @override
  Widget build(BuildContext context) {
    return PrismApp(
      navigatorKey: globalState.navigatorKey,
      localizationsDelegates: const [
        appLocalizationsDelegate,
        AppUiLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (_, child) => ThemeManager(child: child!),
      home: const HomePage(),
    );
  }
}
