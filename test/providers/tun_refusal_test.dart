import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/core_mocks.dart';
import '../helpers/test_profiles.dart';
import 'setup_action_test.dart' show TestSetupAction;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(const CoreOptionsArg(testUrl: ''));
    registerFallbackValue(const ConfigPatch());
  });

  late ProviderContainer container;
  late TestSetupAction action;

  setUp(() {
    loadAppLocalizations(const Locale('en'));
    final mocks = coreMocks();
    when(() => mocks.api.patchConfig(any())).thenAnswer((_) async => 1);
    action = TestSetupAction()..authorizeResult = AuthorizeCode.error;
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        setupActionProvider.overrideWith(() => action),
        coreHandlerProvider.overrideWithValue(mocks.controller),
      ],
    );
    container.read(setupActionProvider.notifier);
  });

  tearDown(() => container.dispose());

  test('turning TUN off and on again asks once more, so a user who grants it '
      'in Settings is not left without TUN for the run', () async {
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith.tun(enable: true));

    expect(await action.requestAdmin(true), isNull);
    expect(action.authorizeCalls, 1);
    expect(container.read(tunAuthorizationStateProvider), isA<TunDisabled>());

    action.setTun(false);
    expect(
      await action.requestAdmin(false),
      isNull,
      reason: 'a switch that is off asks nothing',
    );

    action.setTun(true);
    expect(await action.requestAdmin(true), isNull);
    expect(
      action.authorizeCalls,
      2,
      reason: 'the switch was turned on again, so the refusal is spent',
    );
  });

  test('a refusal followed by nothing leaves the run without TUN', () async {
    action.setTun(true);

    expect(await action.requestAdmin(true), isNull);
    expect(await action.requestAdmin(true), isNull);
    expect(action.authorizeCalls, 1);
    expect(container.read(tunAuthorizationStateProvider), isA<TunDisabled>());
  });
}
