import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

String _read(String path) => File(path).readAsStringSync();

YamlMap _yaml(String path) => loadYaml(_read(path)) as YamlMap;

/// The four platform configurations must show one brand and one identifier,
/// while the constants the Core and the Helper match on stay untouched.
///
/// [appName] is a protocol constant: the Helper only accepts a Core socket
/// under a directory of that name, and subscription servers match it in the
/// User-Agent. [brandName] is what a person sees. Renaming one for the other
/// breaks the app in a way no build error catches, so this pins both.
void main() {
  test('the app shows the LoxCloud brand over the FlClash protocol name', () {
    expect(brandName, 'LoxCloud');
    expect(packageName, 'com.loxcloud.clash');

    expect(appName, 'FlClash', reason: 'the Core and Helper match on this');
    expect(appHelperService, 'FlClashHelperService');
    expect(helperSocketPath, '/run/flclash/helper.sock');
    expect(helperUnitName, 'flclash-helper.service');
    expect(coreFileName, 'FlClashCore');
  });

  test('macOS names and labels the bundle as the brand', () {
    expect(
      _read('macos/Runner/Configs/AppInfo.xcconfig'),
      contains('PRODUCT_NAME = $brandName\n'),
    );
    expect(
      _read('macos/Runner/Configs/AppInfo.xcconfig'),
      contains('PRODUCT_BUNDLE_IDENTIFIER = $packageName\n'),
    );
    expect(
      'INFOPLIST_KEY_CFBundleDisplayName = $brandName;'
          .allMatches(_read('macos/Runner.xcodeproj/project.pbxproj'))
          .length,
      3,
    );
    expect(_yaml('build_config.yaml')['core_bundle_id'], '$packageName.core');
    final dmg = _yaml('macos/packaging/dmg/make_config.yaml');
    expect(dmg['title'], brandName);
    expect(
      (dmg['contents'] as YamlList).map((item) => item['path']),
      contains('$brandName.app'),
    );
  });

  test('Windows names the installer, folders and data directory', () {
    const productDirectory = 'clash';
    const binary = brandName;
    expect(
      _read('windows/CMakeLists.txt'),
      contains('set(BINARY_NAME "$binary")'),
    );
    final runner = _read('windows/runner/Runner.rc');
    expect(runner, contains('"FileDescription", "$brandName"'));
    expect(runner, contains('"ProductName", "$productDirectory"'));
    expect(runner, contains('"OriginalFilename", "$binary.exe"'));
    expect(runner, contains('"InternalName", "clash"'));
    expect(
      _read('windows/runner/main.cpp'),
      contains('window.Create(L"$brandName"'),
    );

    final installer = _yaml('windows/packaging/exe/make_config.yaml');
    expect(installer['app_name'], brandName);
    expect(installer['display_name'], brandName);
    expect(installer['executable_name'], '$binary.exe');
    expect(installer['app_id'], '728B3532-C74B-4870-9068-BE70FE12A3E6');
    expect(installer['install_dir_name'], isNull);
    // Runner.rc sets CompanyName to the brand, so path_provider puts the data
    // under it; the uninstaller has to look there.
    expect(
      _read('windows/packaging/exe/inno_setup.iss'),
      contains(
        r'{userappdata}\'
        '$brandName\\'
        '$productDirectory',
      ),
    );
    // The Helper and the Core keep their protocol names, which the uninstaller
    // still has to stop and unregister.
    expect(
      _read('windows/packaging/exe/inno_setup.iss'),
      contains('FlClashHelperService'),
    );
  });

  test('Linux installs under the app binary and package names', () {
    expect(
      _read('linux/CMakeLists.txt'),
      contains('set(BINARY_NAME "$brandName")'),
    );
    expect(
      _read('linux/CMakeLists.txt'),
      contains('set(APPLICATION_ID "$packageName")'),
    );
    expect(
      '"$brandName"'.allMatches(_read('linux/runner/my_application.cc')).length,
      2,
    );
    for (final format in ['deb', 'rpm', 'appimage']) {
      final config = _yaml('linux/packaging/$format/make_config.yaml');
      expect(config['display_name'], brandName, reason: format);
      expect(config['generic_name'], brandName, reason: format);
    }
    expect(
      _yaml('linux/packaging/deb/make_config.yaml')['package_name'],
      brandName,
    );
    expect(
      _yaml('linux/packaging/rpm/make_config.yaml')['package_name'],
      isNull,
    );
    // The unit the app writes and the packaging tears down is the Helper's own
    // name, not the brand.
    expect(
      _read('linux/packaging/deb/make_config.yaml'),
      contains(helperUnitName),
    );
  });

  test('Android installs and labels the launcher as the app', () {
    expect(
      _read('android/common/src/main/res/values/strings.xml'),
      contains('<string name="app_name">$brandName</string>'),
    );
    expect(
      _read('android/app/build.gradle.kts'),
      contains('applicationId = "$packageName"'),
    );
    expect(
      _read('android/app/build.gradle.kts'),
      contains('namespace = "$packageName"'),
    );
  });

  test('every Android module ships under the LoxCloud package', () {
    for (final module in ['common', 'core', 'service']) {
      expect(
        _read('android/$module/build.gradle.kts'),
        contains('namespace = "$packageName.$module"'),
        reason: module,
      );
    }
    // The channel names the Dart side registers are built from [packageName],
    // and the Kotlin side from Components.PACKAGE_NAME, so both must agree.
    expect(
      _read(
        'android/common/src/main/java/com/loxcloud/clash/common/'
        'Components.kt',
      ),
      contains('PACKAGE_NAME = "$packageName"'),
    );
    expect(
      Directory('android/app/src/main/kotlin/com/loxcloud/clash').existsSync(),
      isTrue,
    );
  });
}
