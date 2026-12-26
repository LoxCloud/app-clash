import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/mitm_trust.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// Every name a user has to read, type or look for in a system setting is the
/// brand. Every name the Core, the Helper, the system or a subscription server
/// matches on stays upstream's, because renaming one breaks the app in a way no
/// build error catches.
///
/// `test/tool/app_identity_test.dart` pins the four platform manifests; this
/// file pins the copy inside them — the seven ARB locales, the About page's
/// GPL-3.0 credits, and the strings the Android and macOS runners show.
void main() {
  const arbFiles = [
    'arb/intl_en.arb',
    'arb/intl_zh.arb',
    'arb/intl_es.arb',
    'arb/intl_fr.arb',
    'arb/intl_ja.arb',
    'arb/intl_ko.arb',
    'arb/intl_ru.arb',
  ];

  /// The names that are real files, services or modules a person is told to
  /// look for. They stay as they are in every locale, or the instructions point
  /// at something that does not exist.
  const protectedNames = [
    'FlClashHelperService',
    'FlClashCore',
    'FlClash MITM CA',
  ];

  /// [text] with [protectedNames] blanked out, so what is left is the brand
  /// copy a user reads.
  String withoutProtected(String text) {
    var masked = text;
    for (final name in protectedNames) {
      masked = masked.replaceAll(name, '');
    }
    return masked;
  }

  group('the localized copy', () {
    test('never names the upstream app in any locale', () {
      for (final path in arbFiles) {
        expect(
          withoutProtected(_read(path)),
          isNot(contains('FlClash')),
          reason:
              '$path still shows the upstream app name to a user; only the '
              'service, Core and module names stay, and those are blanked here',
        );
      }
    });

    test('keeps the three real names a person is told to look for', () {
      // Removing these would send someone looking for a service, executable or
      // Magisk module that does not exist under the brand name.
      for (final path in arbFiles) {
        for (final name in protectedNames) {
          expect(
            _read(path),
            contains(name),
            reason: '$path must keep $name, which is what the system has',
          );
        }
      }
    });

    test('the generated Dart carries the brand and the protected names', () {
      for (final path in [
        'lib/l10n/l10n_en.dart',
        'lib/l10n/l10n_zh.dart',
        'lib/l10n/l10n_es.dart',
        'lib/l10n/l10n_fr.dart',
        'lib/l10n/l10n_ja.dart',
        'lib/l10n/l10n_ko.dart',
        'lib/l10n/l10n_ru.dart',
      ]) {
        final text = _read(path);
        expect(
          withoutProtected(text),
          isNot(contains('FlClash')),
          reason: '$path is generated from the ARB and must be regenerated',
        );
        for (final name in protectedNames) {
          expect(text, contains(name), reason: '$path lost $name');
        }
      }
    });

    test('the brand copy is LoxCloud, not an empty replacement', () {
      // A careless delete would leave "Reinstall  to restore it." behind.
      final english = _read('arb/intl_en.arb');
      expect(english, contains('LoxCloud'));
      expect(
        RegExp(r'\s{2,}(to|is|will|can|from)\b').hasMatch(english),
        isFalse,
        reason: 'a name was removed without putting the brand in its place',
      );
    });
  });

  group('the About page credits', () {
    test('keeps the three upstream projects GPL-3.0 asks for', () {
      final about = _read('lib/views/about.dart');

      // The links, not the brand: these name the projects the app is built on.
      expect(about, contains('github.com/concord-net/concord'));
      expect(about, contains('github.com/chen08209/prism_ui'));
      expect(
        about,
        contains(r'https://github.com/$upstreamRepository'),
        reason: 'the upstream app is the third credit',
      );
      expect(upstreamRepository, 'concord-net/FlClash');
    });

    test('still declares GPL-3.0', () {
      expect(_read('lib/views/about.dart'), contains('GPL-3.0'));
    });
  });

  group('the runner strings a user sees', () {
    test('Android labels its debug build as the brand', () {
      final manifest = _read('android/app/src/debug/AndroidManifest.xml');

      expect(manifest, contains('android:label="LoxCloud Debug"'));
      expect(manifest, isNot(contains('FlClash Debug')));
    });

    test('Android notifies under the brand, with a brand default title', () {
      final params = _read(
        'android/service/src/main/java/com/loxcloud/clash/service/models/'
        'NotificationParams.kt',
      );
      expect(params, contains('val title: String = "LoxCloud"'));

      final module = _read(
        'android/service/src/main/java/com/loxcloud/clash/service/modules/'
        'NotificationModule.kt',
      );
      expect(module, contains('setContentTitle("LoxCloud")'));
    });

    test('the Android profile name defaults to the brand', () {
      final state = _read(
        'android/app/src/main/kotlin/com/loxcloud/clash/models/State.kt',
      );

      expect(state, contains('currentProfileName: String = "LoxCloud"'));
    });

    test('the Android unit tests agree with those defaults', () {
      expect(
        _read('android/tests/service/ServiceConfigTest.kt'),
        contains('assertEquals("LoxCloud", defaults.title)'),
      );
      final state = _read('android/tests/app/SharedStateTest.kt');
      expect(
        state,
        contains('assertEquals("LoxCloud", defaults.currentProfileName)'),
      );
      expect(
        state,
        contains('assertEquals("LoxCloud", state.currentProfileName)'),
      );
    });

    test('macOS names its menus and window as the brand', () {
      final menu = _read('macos/Runner/Base.lproj/MainMenu.xib');

      // The xib ships with an APP_NAME placeholder; left in place, a person
      // reads "About APP_NAME" in the menu bar.
      expect(menu, isNot(contains('APP_NAME')));
      expect(menu, contains('title="About LoxCloud"'));
      expect(menu, contains('title="Quit LoxCloud"'));
    });

    test('Windows carries the brand in its copyright, not the old author', () {
      final rc = _read('windows/runner/Runner.rc');

      expect(
        rc,
        contains('"Copyright (C) 2025 LoxCloud. All rights reserved."'),
      );
      expect(rc, isNot(contains('com.follow')));
    });
  });

  group('the protocol constants stay upstream', () {
    test('the names the Core, the Helper and a server match on', () {
      expect(appName, 'FlClash');
      expect(appHelperService, 'FlClashHelperService');
      expect(helperSocketPath, '/run/flclash/helper.sock');
      expect(helperUnitName, 'flclash-helper.service');
      expect(helperUnitPath, '/etc/systemd/system/flclash-helper.service');
      expect(helperProtocolVersionHeader, 'x-flclash-helper-protocol');
      expect(linuxUrlHandlerDesktopId, 'flclash-url-handler.desktop');
      expect(upstreamRepository, 'concord-net/FlClash');
      expect(coreFileName, 'FlClashCore');
      expect(windowsPipeName, startsWith(r'\\.\pipe\FlClashCore_'));
      expect(unixSocketPath, contains('/FlClash/'));
    });

    test('the MITM CA module and certificate names', () {
      // The module name has to match android/app/src/main/assets/mitm_ca/
      // module.prop, which is what a root manager shows.
      expect(mitmCertificateFileName, 'FlClash CA.crt');
      expect(
        _read('android/app/src/main/assets/mitm_ca/module.prop'),
        contains('name=FlClash MITM CA'),
      );
    });

    test('the profile lock file the Android service guards', () {
      expect(
        _read('lib/common/path.dart'),
        contains("'FlClash.lock'"),
        reason: 'the Kotlin side guards the same name',
      );
      expect(
        _read(
          'android/service/src/main/java/com/loxcloud/clash/service/'
          'FilesProvider.kt',
        ),
        contains('"FlClash.lock"'),
      );
    });

    test('the brand is a separate constant, so the two cannot be swapped', () {
      expect(brandName, 'LoxCloud');
      expect(
        brandName,
        isNot(appName),
        reason: 'one is shown, the other is matched on',
      );
    });
  });
}
