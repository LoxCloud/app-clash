import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'android.dart';
import 'context.dart';
import 'steps.dart';

const androidApplicationId = 'com.loxcloud.clash';
const signingCertificateVariable = 'ANDROID_SIGNING_CERT_SHA256';

const _signingProperties = ['storePassword', 'keyAlias', 'keyPassword'];

/// Mirrors `hasReleaseSigning` in android/app/build.gradle.kts, which falls
/// back to the debug key when every part is missing.
List<String> missingSigningParts(String root) {
  final properties = _localProperties(root);
  return [
    if (!File(p.join(root, 'android/app/keystore.jks')).existsSync())
      'android/app/keystore.jks',
    for (final name in _signingProperties)
      if ((properties[name] ?? '').isEmpty) name,
  ];
}

/// Whether the build is signed with the debug key. Throws unless the run asked
/// for that by name.
bool resolveDebugSigning(
  List<String> missing, {
  required String env,
  required bool allowDebugSigning,
}) {
  if (allowDebugSigning && env == 'stable') {
    throw const PackageError(
      '--allow-debug-signing is for test builds, not for --env stable',
    );
  }
  if (missing.isEmpty) return false;
  final parts = missing.join(', ');
  if (missing.length <= _signingProperties.length) {
    throw PackageError('the Android signing setup is incomplete: no $parts');
  }
  if (!allowDebugSigning) {
    throw PackageError(
      'no Android release key: $parts. A test build passes '
      '--allow-debug-signing',
    );
  }
  return true;
}

typedef ApkIdentity = ({String applicationId, List<String> certificates});

/// Reads `apksigner verify --print-certs` and `aapt2 dump packagename`.
ApkIdentity parseApkIdentity({
  required String certificates,
  required String packageName,
}) {
  return (
    applicationId: packageName.trim(),
    certificates: {
      for (final match in RegExp(
        'certificate SHA-256 digest: ([0-9a-fA-F]{64})',
      ).allMatches(certificates))
        match[1]!.toLowerCase(),
    }.toList(),
  );
}

void checkApkIdentity(
  String name,
  ApkIdentity identity, {
  required bool debugSigned,
  String? expectedCertificate,
}) {
  final applicationId = debugSigned
      ? '$androidApplicationId.dev'
      : androidApplicationId;
  if (identity.applicationId != applicationId) {
    throw PackageError(
      '$name is ${identity.applicationId}, not $applicationId',
    );
  }
  if (identity.certificates.length != 1) {
    throw PackageError(
      '$name has ${identity.certificates.length} signing certificates, not 1',
    );
  }
  final expected = expectedCertificate?.replaceAll(':', '').trim();
  if (debugSigned || expected == null || expected.isEmpty) return;
  if (identity.certificates.single != expected.toLowerCase()) {
    throw PackageError(
      '$name is signed by ${identity.certificates.single}, '
      'not by $signingCertificateVariable',
    );
  }
}

Task verifyApkSigning(
  PackageContext context,
  List<ReleaseArch> arches, {
  required bool debugSigned,
}) {
  final key = debugSigned ? 'debug key' : 'release key';
  return Task('check the application id and the $key of each APK', () async {
    final tools = _buildTools(context.root);
    for (final arch in arches) {
      final apk = context.path('$apkOutputPath/${flutterApkName(arch)}');
      final identity = parseApkIdentity(
        certificates: await capture(
          p.join(tools, Platform.isWindows ? 'apksigner.bat' : 'apksigner'),
          ['verify', '--print-certs', apk],
        ),
        packageName: await capture(p.join(tools, 'aapt2'), [
          'dump',
          'packagename',
          apk,
        ]),
      );
      checkApkIdentity(
        p.basename(apk),
        identity,
        debugSigned: debugSigned,
        expectedCertificate: Platform.environment[signingCertificateVariable],
      );
      stdout.writeln(
        '  ${p.basename(apk)}: ${identity.applicationId}, '
        'certificate SHA-256 ${identity.certificates.single}',
      );
    }
  });
}

Map<String, String> _localProperties(String root) {
  final file = File(p.join(root, 'android/local.properties'));
  if (!file.existsSync()) return const {};
  return {
    for (final line in file.readAsLinesSync())
      if (line.indexOf('=') case final split when split > 0)
        line.substring(0, split).trim(): line.substring(split + 1).trim(),
  };
}

String _buildTools(String root) {
  final sdk =
      Platform.environment['ANDROID_HOME'] ?? _localProperties(root)['sdk.dir'];
  final directory = Directory(p.join(sdk ?? '', 'build-tools'));
  final versions = sdk == null || !directory.existsSync()
      ? const <String>[]
      : [
          for (final entry in directory.listSync().whereType<Directory>())
            if (RegExp(r'^\d+\.\d+\.\d+$').hasMatch(p.basename(entry.path)))
              entry.path,
        ];
  if (versions.isEmpty) {
    throw const PackageError(
      'no Android build-tools under ANDROID_HOME to verify the APK with',
    );
  }
  int major(String path) => int.parse(p.basename(path).split('.').first);
  return versions.reduce((a, b) => major(b) > major(a) ? b : a);
}
