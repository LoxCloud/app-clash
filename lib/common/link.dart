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

sealed class LinkRoute {
  const LinkRoute();
}

final class LinkImportRoute extends LinkRoute {
  const LinkImportRoute(this.url);

  final String url;
}

/// A placeholder until the sign-in flow exists.
final class LinkOAuthCallbackRoute extends LinkRoute {
  const LinkOAuthCallbackRoute({this.code, this.state, this.error});

  final String? code;
  final String? state;
  final String? error;

  String get describe => 'lox://oauth/callback';

  @override
  String toString() => describe;
}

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

/// An import [url] without the parts that can carry a credential, for display.
String importLinkLabel(String url) {
  final web = url.webUri;
  final uri = web ?? Uri.tryParse(url);
  // Without user info, a share link's host is its encoded payload.
  if (uri == null || (web == null && uri.userInfo.isEmpty)) {
    final scheme = url.substring(0, url.indexOf('://'));
    return '$scheme://…';
  }
  final authority = uri.authority.split('@').last;
  return '${uri.scheme}://$authority${web == null ? '' : uri.path}';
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
