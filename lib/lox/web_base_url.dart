/// Where the LoxCloud web panel lives, and the pages this app links out to.
///
/// The panel is where purchases, renewals and tickets live; this app deliberately
/// has no native screens for them, so these are the only entry points.
library;

/// The panel a build points at when nothing else is configured.
const defaultWebBaseUrl = 'https://panel.loxcloud.com';

/// `--dart-define=LOX_WEB_BASE_URL=https://panel.example.com`.
const _compiledWebBaseUrl = String.fromEnvironment('LOX_WEB_BASE_URL');

/// The panel base, without a trailing slash: the build's own, else the one the
/// backend names, else the default.
Uri resolveWebBaseUrl({Uri? published}) {
  final compiled = parseWebBaseUrl(_compiledWebBaseUrl);
  return compiled ?? published ?? Uri.parse(defaultWebBaseUrl);
}

/// Reads a panel base URL, or returns null when [value] is not one.
///
/// Same rules as the API address: http or https, a host, no path, no
/// credentials.
Uri? parseWebBaseUrl(String? value) {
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

/// The pages the account section links out to.
enum LoxWebPage {
  plans('/proxy/plan'),

  /// The order list, where a plan is renewed.
  orders('/proxy/order'),

  /// Support tickets.
  tickets('/tickets');

  const LoxWebPage(this.path);

  final String path;

  Uri resolve(Uri base, [String? id]) =>
      base.replace(path: id == null ? path : '$path/$id');
}

Uri? resolveWebPath(Uri base, String path) {
  final uri = Uri.tryParse(path.trim());
  if (uri == null || uri.toString().isEmpty) return null;
  if (uri.hasScheme) {
    return uri.scheme == 'https' && uri.host.isNotEmpty ? uri : null;
  }
  return uri.path.startsWith('/') && !uri.hasAuthority
      ? base.resolveUri(uri)
      : null;
}
