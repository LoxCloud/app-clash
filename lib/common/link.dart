import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:native/link.dart';

import 'constant.dart';
import 'protocol.dart';
import 'string.dart';

String? profileUrlFromQrCodes(Iterable<String?> values) {
  for (final value in values) {
    final text = value?.trim();
    if (text == null || text.isEmpty) {
      continue;
    }
    if (text.isUrl || text.isShareLink) {
      return text;
    }
    final uri = Uri.tryParse(text);
    if (uri == null || !protocolSchemes.contains(uri.scheme)) {
      continue;
    }
    final route = linkRouteOf(uri);
    if (route is LinkImportRoute) {
      return route.url;
    }
  }
  return null;
}

final _linkControlChars = RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]');

/// What a deep link asks the app to do.
sealed class LinkRoute {
  const LinkRoute();
}

/// A profile to import, already checked for a control character, a bidi
/// override and a scheme the importer accepts.
final class LinkImportRoute extends LinkRoute {
  const LinkImportRoute(this.url);

  /// The full URL, which the importer is handed once the user confirms.
  /// Anything shown or logged first goes through [redactLinkText].
  final String url;
}

/// `lox://oauth/callback`, a placeholder until the sign-in flow exists.
final class LinkOAuthCallbackRoute extends LinkRoute {
  const LinkOAuthCallbackRoute({this.code, this.state, this.error});

  /// Credentials: [describe] is the only form a log may carry.
  final String? code;
  final String? state;
  final String? error;

  String get describe => 'lox://oauth/callback';

  @override
  String toString() => describe;
}

/// Reads [uri] as one of the app's routes, or null for anything else.
///
/// The authority is the first path segment: `lox://import` parses as host
/// `import`, and `lox://oauth/callback` as host `oauth` with path `/callback`.
LinkRoute? linkRouteOf(Uri uri) {
  if (!protocolSchemes.contains(uri.scheme)) {
    return null;
  }
  if (uri.host == 'install-config') {
    return _importRoute(uri);
  }
  if (uri.scheme != 'lox') {
    return null;
  }
  final path = uri.path.startsWith('/') ? uri.path : '/${uri.path}';
  final segments = [
    if (uri.host.isNotEmpty) uri.host,
    ...path.split('/').where((segment) => segment.isNotEmpty),
  ];
  return switch (segments) {
    ['import'] => _importRoute(uri),
    ['oauth', 'callback'] => LinkOAuthCallbackRoute(
      code: _queryValue(uri, 'code'),
      state: _queryValue(uri, 'state'),
      error: _queryValue(uri, 'error'),
    ),
    _ => null,
  };
}

/// The `url` a route imports, or null when it carries none that is safe.
LinkImportRoute? _importRoute(Uri uri) {
  final url = uri.queryParameters['url']?.trim();
  if (url == null ||
      url.isEmpty ||
      _linkControlChars.hasMatch(url) ||
      !(url.isUrl || url.isShareLink)) {
    return null;
  }
  return LinkImportRoute(url);
}

String? _queryValue(Uri uri, String name) {
  final value = uri.queryParameters[name]?.trim();
  return value == null || value.isEmpty ? null : value;
}

/// The query parameters whose value is a credential in a deep link.
///
/// `code` and `state` are OAuth credentials that only a `lox://` link carries.
/// They stay out of `lib/lox/redact.dart`: an API error can mention a business
/// `code=`, which is not a secret, and redacting it there would blind a report.
const _linkSecretParameters = {
  'passwd',
  'password',
  'pass',
  'pwd',
  'token',
  'access_token',
  'refresh_token',
  'accesstoken',
  'refreshtoken',
  'api_key',
  'apikey',
  'secret',
  'auth',
  'authorization',
  'code',
  'state',
  'sig',
  'signature',
};

final _linkQueryParameter = RegExp(
  r'([?&])([A-Za-z0-9_\-]+)=([^&#\s]*)',
  caseSensitive: false,
);

/// [text] with every credential a deep link can carry hidden.
///
/// A subscription URL's query goes whole — it identifies an order even without
/// `passwd` — while the link that carried it keeps its shape. An encoded
/// subscription link is decoded and read again, since its `passwd` is invisible
/// to a query-parameter scan while percent-encoded. It lives here, not beside
/// `lib/lox/redact.dart`, because `lib/common` may not import that layer.
String redactLinkText(String text) {
  if (text.isEmpty) return text;
  final redacted = text.replaceAllMapped(_linkQueryParameter, (match) {
    final name = match.group(2)!;
    final value = match.group(3)!;
    if (name.toLowerCase() == 'url' && value.isNotEmpty) {
      return '${match.group(1)}$name=${_redactNestedUrl(value)}';
    }
    if (!_linkSecretParameters.contains(name.toLowerCase())) {
      return match.group(0)!;
    }
    return '${match.group(1)}$name=$linkRedacted';
  });
  return _withoutSubscriptionQueries(redacted);
}

/// [text] with the query of any http(s) URL in it dropped, when that query
/// carries a credential: the other parameters identify the order too. A URL
/// carrying `?page=2` is a link in a sentence, and cutting its query would
/// change what the reader sees for no gain.
String _withoutSubscriptionQueries(String text) {
  return text.replaceAllMapped(_httpUrl, (match) {
    final original = match.group(0)!;
    final parsed = Uri.tryParse(original);
    if (parsed == null || !_carriesCredential(parsed)) return original;
    final authority = parsed.hasPort
        ? '${parsed.host}:${parsed.port}'
        : parsed.host;
    return '${parsed.scheme}://$authority${parsed.path}';
  });
}

bool _carriesCredential(Uri url) {
  return url.queryParameters.keys.any(
    (name) => _linkSecretParameters.contains(name.toLowerCase()),
  );
}

final _httpUrl = RegExp(
  r'https?://[^\s?#]+(?:\?[^\s#]*)?(?:#[^\s]*)?',
  caseSensitive: false,
);

/// What a hidden value is replaced with.
const linkRedacted = '«redacted»';

/// [encoded] with its own query dropped, when it parses as a URL at all.
///
/// `&` is re-encoded in the fallback so a value that was not a URL cannot
/// pretend to be two parameters once decoded.
String _redactNestedUrl(String encoded) {
  final decoded = Uri.decodeComponent(encoded);
  final parsed = Uri.tryParse(decoded);
  if (parsed == null || parsed.host.isEmpty) {
    return redactLinkText(decoded).replaceAll('&', '%26');
  }
  final Uri(:scheme, :host, :port, :hasPort, :path) = parsed;
  final authority = hasPort ? '$host:$port' : host;
  return '$scheme://$authority$path';
}

const _linkChannel = MethodChannel('$packageName/link');

/// The links Android hands MainActivity. The plugin holds those that come
/// before `takeLinks` and pushes the rest, holding again any nobody takes.
@visibleForTesting
Stream<Uri> androidLinks([MethodChannel channel = _linkChannel]) {
  late final StreamController<Uri> controller;
  void add(Object? link) {
    final uri = link is String ? Uri.tryParse(link) : null;
    if (uri != null) {
      controller.add(uri);
    }
  }

  controller = StreamController<Uri>(
    onListen: () async {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'link') {
          throw MissingPluginException();
        }
        add(call.arguments);
      });
      final pending = await channel.invokeListMethod<String>('takeLinks');
      pending?.forEach(add);
    },
    onCancel: () {
      channel.setMethodCallHandler(null);
      return controller.close();
    },
  );
  return controller.stream;
}

class LinkManager {
  static LinkManager? _instance;
  StreamSubscription? subscription;

  LinkManager._internal();

  @visibleForTesting
  Stream<Uri> Function() uriLinkStream = () =>
      Platform.isAndroid ? androidLinks() : desktopLinks();

  Future<void> initAppLinksListen(
    Function(String url) installConfigCallBack, {
    void Function(LinkOAuthCallbackRoute route)? oauthCallback,
  }) async {
    destroy();
    subscription = uriLinkStream().listen((uri) {
      switch (linkRouteOf(uri)) {
        case final LinkImportRoute route:
          installConfigCallBack(route.url);
        case final LinkOAuthCallbackRoute route:
          oauthCallback?.call(route);
        case null:
          break;
      }
    });
  }

  void destroy() {
    if (subscription != null) {
      subscription?.cancel();
      subscription = null;
    }
  }

  factory LinkManager() {
    _instance ??= LinkManager._internal();
    return _instance!;
  }
}

final linkManager = LinkManager();
