import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the operator set for every client, from `GetClientConfig`.
final class LoxClientConfig {
  const LoxClientConfig({
    this.apiEndpoints = const [],
    this.dashUrl,
    this.maintenance = false,
    this.maintenanceMessage = '',
    this.features = const {},
  });

  /// Best first, as the backend orders them.
  final List<Uri> apiEndpoints;
  final Uri? dashUrl;
  final bool maintenance;
  final String maintenanceMessage;
  final Map<String, bool> features;

  /// A switch the backend does not name stays on, so a config that could not be
  /// loaded hides nothing.
  bool allows(String feature) => features[feature] ?? true;

  static LoxClientConfig fromResponse(Map<String, Object?> body) {
    return LoxClientConfig(
      apiEndpoints: [
        for (final item in protoList(body['apiEndpoints']))
          ?parseLoxEndpoint(protoString(protoMessage(item)['endpoint'])),
      ],
      dashUrl: parseWebBaseUrl(protoString(body['dashUrl'])),
      maintenance: protoBool(body['maintenance']) ?? false,
      maintenanceMessage: (protoString(body['maintenanceMessage']) ?? '')
          .trim(),
      features: {
        for (final MapEntry(:key, :value) in protoMessage(
          body['features'],
        ).entries)
          key: ?protoBool(value),
      },
    );
  }
}

/// An address the session may be sent to without the user choosing it, so
/// https only.
Uri? parseLoxEndpoint(String? value) {
  final uri = parseApiBaseUrl(value);
  return uri?.scheme == 'https' ? uri : null;
}

/// The endpoints the last config named, for a launch that cannot reach the
/// first one.
Future<List<Uri>> readLoxApiEndpoints() async {
  try {
    final saved = json.decode(await preferences.getLoxApiEndpoints() ?? '[]');
    return [
      for (final item in protoList(saved)) ?parseLoxEndpoint(protoString(item)),
    ];
  } on FormatException {
    return const [];
  }
}

final loxClientConfigProvider = FutureProvider<LoxClientConfig>((ref) async {
  final client = ref.watch(loxApiClientProvider);
  try {
    final config = LoxClientConfig.fromResponse(
      await client.unary(
        loxClientService,
        'GetClientConfig',
        allowRefresh: false,
      ),
    );
    await preferences.setLoxApiEndpoints(
      json.encode([for (final uri in config.apiEndpoints) '$uri']),
    );
    return config;
  } on LoxRpcException catch (error) {
    if (error.isTransportFailure && ref.mounted) {
      await ref.read(loxApiBaseUrlProvider.notifier).failOver();
    }
    return const LoxClientConfig();
  }
}, retry: (_, _) => null);

/// The config, or the permissive default until one has loaded.
final loxConfigProvider = Provider<LoxClientConfig>(
  (ref) => ref.watch(loxClientConfigProvider).value ?? const LoxClientConfig(),
);

/// A build newer than this one, from `CheckUpdate`.
final class LoxClientUpdate {
  const LoxClientUpdate({
    required this.version,
    required this.forced,
    this.url,
  });

  final String version;

  /// Whether this build is below the oldest one the backend still supports.
  final bool forced;

  final Uri? url;

  static LoxClientUpdate? fromResponse(Map<String, Object?> body) {
    final forced = protoBool(body['forceUpdate']) ?? false;
    if (!forced && !(protoBool(body['hasUpdate']) ?? false)) return null;
    final links = [...protoList(body['downloadUrls']), body['notesUrl']];
    return LoxClientUpdate(
      version: protoString(body['latestVersion']) ?? '',
      forced: forced,
      url: links
          .map((link) => Uri.tryParse(protoString(link) ?? ''))
          .nonNulls
          .where((uri) => uri.scheme == 'https' && uri.host.isNotEmpty)
          .firstOrNull,
    );
  }
}

/// Null when this build is the newest one, which is also how a platform with no
/// published release reads.
final loxClientUpdateProvider = FutureProvider<LoxClientUpdate?>((ref) async {
  final client = ref.watch(loxApiClientProvider);
  try {
    return LoxClientUpdate.fromResponse(
      await client.unary(
        loxClientService,
        'CheckUpdate',
        body: {
          'platform': Platform.operatingSystem,
          'arch': loxArchOf(Abi.current()),
          'currentVersion': installedVersionName(
            globalState.packageInfo.version,
          ),
        },
        allowRefresh: false,
      ),
    );
  } on LoxRpcException catch (error) {
    if (error.connectCode == LoxConnectCode.notFound) return null;
    rethrow;
  }
}, retry: (_, _) => null);

/// The backend's name for [abi]; empty lets it answer for any architecture.
String loxArchOf(Abi abi) => switch (abi) {
  Abi.androidArm64 ||
  Abi.linuxArm64 ||
  Abi.macosArm64 ||
  Abi.windowsArm64 => 'arm64',
  Abi.androidX64 || Abi.linuxX64 || Abi.macosX64 || Abi.windowsX64 => 'amd64',
  _ => '',
};
