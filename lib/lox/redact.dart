/// Hiding credentials in anything that reaches a log, an error message or a bug
/// report.
///
/// The subscription URLs this app handles carry `passwd=` query parameters, and
/// the tokens it holds are bearer credentials. Neither may appear in a log line,
/// and a `LoxRpcException` message can echo a URI it was given, so redaction
/// happens at the point the text is produced rather than at the point it is
/// printed.
library;

/// What a redacted value is replaced with.
const loxRedacted = '«redacted»';

/// Query parameters whose value is a credential.
const _secretParameters = {
  'passwd',
  'password',
  'pass',
  'pwd',
  'token',
  'access_token',
  'refresh_token',
  'accesstoken',
  'refreshtoken',
  'key',
  'api_key',
  'apikey',
  'secret',
  'auth',
  'authorization',
  'sig',
  'signature',
};

final _queryParameter = RegExp(
  r'([?&]?)([A-Za-z0-9_\-]+)=([^&#\s]*)',
  caseSensitive: false,
);

final _authorizationHeader = RegExp(
  r'(authorization\s*[:=]\s*)(bearer\s+)?[^\s,;"'
  "'"
  r']+',
  caseSensitive: false,
);

final _bareBearer = RegExp(
  r'\b(bearer)\s+[A-Za-z0-9._~+/=-]{8,}',
  caseSensitive: false,
);

final _jwt = RegExp(
  r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
);

/// Redacts every credential in [text], leaving the rest readable.
///
/// Replaces the value of a credential query parameter, an `Authorization` header
/// and its value, a bare `Bearer <token>`, and any JWT.
String redactLoxSecrets(String text) {
  if (text.isEmpty) return text;
  var out = text;
  out = out.replaceAllMapped(_queryParameter, (match) {
    final name = match.group(2)!;
    if (!_secretParameters.contains(name.toLowerCase())) return match.group(0)!;
    return '${match.group(1)}$name=$loxRedacted';
  });
  out = out.replaceAllMapped(
    _authorizationHeader,
    (match) => '${match.group(1)}${match.group(2) ?? ''}$loxRedacted',
  );
  out = out.replaceAllMapped(_bareBearer, (match) {
    return '${match.group(1)} $loxRedacted';
  });
  out = out.replaceAll(_jwt, loxRedacted);
  return out;
}

/// A subscription URL safe to log: the scheme, host and path, with the query and
/// fragment gone.
///
/// The whole query is dropped rather than only `passwd`, because a subscription
/// link's other parameters identify the order too, and nothing needs them in a
/// log line. Built by hand rather than with `Uri.replace`, which would leave a
/// bare `?` and `#` behind.
String redactLoxUrl(Uri url) {
  final authority = url.hasPort ? '${url.host}:${url.port}' : url.host;
  return '${url.scheme}://$authority${url.path}';
}

/// [redactLoxUrl] for a URL that arrived as text, or the redacted text when it
/// is not a URL at all.
String redactLoxUrlString(String url) {
  final parsed = Uri.tryParse(url);
  if (parsed == null || parsed.host.isEmpty) return redactLoxSecrets(url);
  return redactLoxUrl(parsed);
}
