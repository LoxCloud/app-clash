/// Where the LoxCloud API lives, and what this build says about itself.
///
/// The base URL has three sources, in order: the `LOX_API_BASE_URL`
/// `--dart-define`, a value the user saved at runtime, and [defaultApiBaseUrl].
/// The runtime value wins over the compile-time one so a self-hosted or staging
/// API can be tried without rebuilding, which is also what the login page's
/// "API address" field edits.
library;

import 'dart:io';

/// The API a build talks to when nothing else is configured.
const defaultApiBaseUrl = 'https://api.loxcloud.com';

/// `--dart-define=LOX_API_BASE_URL=https://api.example.com`.
const _compiledApiBaseUrl = String.fromEnvironment('LOX_API_BASE_URL');

/// The `--dart-define` value, already normalised, or null when it was absent or
/// unusable.
Uri? get compiledApiBaseUrl => parseApiBaseUrl(_compiledApiBaseUrl);

/// Reads a base URL, or returns null when [value] is not one.
///
/// Accepts `http` and `https` only, requires a host, drops any path (every
/// endpoint is appended to `/api/rpc`), and strips trailing slashes so
/// `https://a.example/` and `https://a.example` agree. Credentials in the URL
/// are refused rather than ignored: silently dropping them would leave someone
/// wondering why their token never arrived.
Uri? parseApiBaseUrl(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
  );
}

/// Which base URL to use: the runtime one, else the compiled one, else the
/// default.
Uri resolveApiBaseUrl({Uri? runtime}) =>
    runtime ?? compiledApiBaseUrl ?? Uri.parse(defaultApiBaseUrl);

/// Headers describing the client, sent on every request.
///
/// Nothing here may carry a credential: these strings go into request logs and
/// bug reports. A device identifier is a random install id, not a hardware id,
/// which is why it is supplied by the caller rather than read from the platform
/// here.
typedef LoxClientMetadataProvider = Map<String, String> Function();

/// The default metadata: the app's name and version, and the platform.
///
/// [appVersion] and [installId] are injected so this file needs no plugin and
/// no platform channel, which keeps it usable from a test.
Map<String, String> defaultClientMetadata({
  String? appVersion,
  String? installId,
  String? platform,
}) {
  return {
    if (appVersion != null && appVersion.isNotEmpty)
      'x-lox-app-version': appVersion,
    'x-lox-platform': platform ?? Platform.operatingSystem,
    if (installId != null && installId.isNotEmpty)
      'x-lox-install-id': installId,
  };
}

/// The metadata headers to send, never overwriting an explicit header.
Map<String, String> mergeMetadata(
  LoxClientMetadataProvider? provider,
  Map<String, String> headers,
) {
  final metadata = provider?.call() ?? const <String, String>{};
  return {
    for (final MapEntry(:key, :value) in metadata.entries)
      if (!headers.keys.any((name) => name.toLowerCase() == key.toLowerCase()))
        key: value,
    ...headers,
  };
}
