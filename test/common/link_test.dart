import 'dart:async';

import 'package:fl_clash/common/link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<Uri> links;
  late List<String> received;

  setUp(() {
    links = StreamController<Uri>.broadcast();
    received = [];
    linkManager.uriLinkStream = () => links.stream;
  });

  tearDown(() async {
    linkManager.destroy();
    await links.close();
  });

  Future<void> listen() async {
    await linkManager.initAppLinksListen(received.add);
  }

  Future<void> emit(String uri) async {
    links.add(Uri.parse(uri));
    await Future<void>.delayed(Duration.zero);
  }

  test('LinkManager is a singleton', () {
    expect(LinkManager(), same(linkManager));
  });

  test('an install-config link reports its url', () async {
    await listen();

    await emit('flclash://install-config?url=https://example.com/a.yaml');

    expect(received, ['https://example.com/a.yaml']);
  });

  test('an install-config link without a url is ignored', () async {
    await listen();

    await emit('flclash://install-config');

    expect(received, isEmpty);
  });

  test('an install-config link with a blank url is ignored', () async {
    await listen();

    await emit('flclash://install-config?url=');
    await emit('flclash://install-config?url=%20');

    expect(received, isEmpty);
  });

  test(
    'an install-config link with a share link delivers it for confirmation',
    () async {
      await listen();
      const share = 'ss://YWVzLTI1Ni1nY206cGFzcw@1.2.3.4:8388#node';

      await emit(
        'clash://install-config?url=${Uri.encodeQueryComponent(share)}',
      );
      await emit(
        'flclash://install-config?url=${Uri.encodeQueryComponent('vless://uuid@example.com:443#v')}',
      );

      expect(received, [share, 'vless://uuid@example.com:443#v']);
    },
  );

  test(
    'an install-config link with a non-http or control-char url is ignored',
    () async {
      await listen();

      await emit('flclash://install-config?url=file:///etc/passwd');
      await emit(
        'flclash://install-config?url=https://example.com/a.yaml%0Aevil',
      );
      await emit(
        'flclash://install-config?url=${Uri.encodeQueryComponent('ss://abc@1.2.3.4:443\x07#bad')}',
      );
      await emit(
        'flclash://install-config?url=${Uri.encodeQueryComponent('vless://a@b:443#\u202Ertl')}',
      );

      expect(received, isEmpty);
    },
  );

  test('a link for another host is ignored', () async {
    await listen();

    await emit('flclash://open-profile?url=https://example.com/a.yaml');

    expect(received, isEmpty);
  });

  test('listening again replaces the previous subscription', () async {
    await listen();
    final first = linkManager.subscription;

    await listen();

    expect(linkManager.subscription, isNot(same(first)));

    await emit('flclash://install-config?url=https://example.com/a.yaml');

    expect(received, ['https://example.com/a.yaml']);
  });

  test('a link with a scheme the app does not claim is ignored', () async {
    await listen();

    await emit('https://install-config?url=https://example.com/a.yaml');

    expect(received, isEmpty);
  });

  group('the lox scheme', () {
    test('lox://import?url= is an import, like install-config', () async {
      await listen();

      await emit('lox://import?url=https://example.com/a.yaml');

      expect(received, ['https://example.com/a.yaml']);
    });

    test('lox://install-config?url= is accepted too', () async {
      await listen();

      await emit('lox://install-config?url=https://example.com/a.yaml');

      expect(received, ['https://example.com/a.yaml']);
    });

    test('lox://import carries a share link through', () async {
      await listen();
      const share = 'ss://YWVzLTI1Ni1nY206cGFzcw@1.2.3.4:8388#node';

      await emit('lox://import?url=${Uri.encodeQueryComponent(share)}');

      expect(received, [share]);
    });

    test('lox://import rejects what install-config rejects', () async {
      await listen();

      await emit('lox://import?url=file:///etc/passwd');
      await emit('lox://import?url=https://example.com/a.yaml%0Aevil');
      await emit(
        'lox://import?url=${Uri.encodeQueryComponent('ss://abc@1.2.3.4:443\x07#bad')}',
      );
      await emit(
        'lox://import?url=${Uri.encodeQueryComponent('vless://a@b:443#\u202Ertl')}',
      );
      await emit('lox://import');
      await emit('lox://import?url=');

      expect(received, isEmpty);
    });

    test('an unknown lox route is ignored', () async {
      await listen();

      await emit('lox://open-profile?url=https://example.com/a.yaml');
      await emit('lox://import/extra?url=https://example.com/a.yaml');

      expect(received, isEmpty);
    });
  });

  group('lox://oauth/callback', () {
    late List<LinkOAuthCallbackRoute> callbacks;

    setUp(() {
      callbacks = [];
    });

    Future<void> listenOAuth() async {
      await linkManager.initAppLinksListen(
        received.add,
        oauthCallback: callbacks.add,
      );
    }

    test('reaches its own handler and imports nothing', () async {
      await listenOAuth();

      await emit('lox://oauth/callback?code=abc123&state=xyz789');

      expect(
        received,
        isEmpty,
        reason: 'a callback must never be read as a profile import',
      );
      expect(callbacks, hasLength(1));
      expect(callbacks.single.code, 'abc123');
      expect(callbacks.single.state, 'xyz789');
      expect(callbacks.single.error, isNull);
    });

    test('reads an error callback without a code', () async {
      await listenOAuth();

      await emit('lox://oauth/callback?error=access_denied');

      expect(callbacks.single.error, 'access_denied');
      expect(callbacks.single.code, isNull);
    });

    test('its printable form drops every parameter', () async {
      await listenOAuth();

      await emit('lox://oauth/callback?code=abc123&state=xyz789');

      final route = callbacks.single;
      expect(route.describe, 'lox://oauth/callback');
      expect(route.toString(), isNot(contains('abc123')));
      expect(route.toString(), isNot(contains('xyz789')));
    });

    test('without a handler the route is dropped, not imported', () async {
      await listen();

      await emit('lox://oauth/callback?code=abc123');

      expect(received, isEmpty);
    });
  });

  group('linkRouteOf', () {
    test('reads every scheme install-config form', () {
      for (final scheme in ['clash', 'clashmeta', 'flclash', 'lox']) {
        final route = linkRouteOf(
          Uri.parse('$scheme://install-config?url=https://example.com/a.yaml'),
        );
        expect(route, isA<LinkImportRoute>(), reason: scheme);
        expect((route! as LinkImportRoute).url, 'https://example.com/a.yaml');
      }
    });

    test('is null for a scheme the app does not claim', () {
      expect(
        linkRouteOf(Uri.parse('other://install-config?url=https://a.test/x')),
        isNull,
      );
      expect(
        linkRouteOf(Uri.parse('https://install-config?url=https://a.test/x')),
        isNull,
      );
    });

    test('is null for a host the upstream schemes never carry', () {
      expect(
        linkRouteOf(Uri.parse('clash://oauth/callback?code=abc')),
        isNull,
        reason: 'only lox:// carries the OAuth route',
      );
    });
  });

  group('androidLinks', () {
    const channel = MethodChannel('test/link');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> push(String link) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('link', link)),
        (_) {},
      );
    }

    test('delivers the held links, then pushed ones', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return ['flclash://install-config?url=https://example.com/a.yaml'];
      });
      final uris = <Uri>[];
      final subscription = androidLinks(channel).listen(uris.add);
      await pumpEventQueue();

      await push('flclash://install-config?url=https://example.com/b.yaml');
      await pumpEventQueue();

      expect(calls, ['takeLinks']);
      expect(uris.map((uri) => uri.queryParameters['url']), [
        'https://example.com/a.yaml',
        'https://example.com/b.yaml',
      ]);
      await subscription.cancel();
    });
  });

  test('destroy stops delivery and is safe to repeat', () async {
    await listen();

    linkManager.destroy();
    linkManager.destroy();
    await emit('flclash://install-config?url=https://example.com/a.yaml');

    expect(linkManager.subscription, isNull);
    expect(received, isEmpty);
  });

  group('profileUrlFromQrCodes', () {
    test('accepts a bare url with surrounding whitespace', () {
      expect(
        profileUrlFromQrCodes([' https://example.com/sub?token=1\n']),
        'https://example.com/sub?token=1',
      );
    });

    test('unwraps the url of an install-config link for every scheme', () {
      for (final scheme in ['clash', 'clashmeta', 'flclash', 'lox']) {
        expect(
          profileUrlFromQrCodes([
            '$scheme://install-config?url=https%3A%2F%2Fexample.com%2Fa.yaml',
          ]),
          'https://example.com/a.yaml',
          reason: scheme,
        );
      }
    });

    test('unwraps lox://import, which no other scheme carries', () {
      expect(
        profileUrlFromQrCodes([
          'lox://import?url=https%3A%2F%2Fexample.com%2Fa.yaml',
        ]),
        'https://example.com/a.yaml',
      );
      expect(
        profileUrlFromQrCodes([
          'lox://import?url=${Uri.encodeQueryComponent('ss://abc@1.2.3.4:443#n')}',
        ]),
        'ss://abc@1.2.3.4:443#n',
      );
    });

    test('rejects codes that carry no profile url', () {
      expect(
        profileUrlFromQrCodes([
          null,
          '',
          'plain text',
          'https://',
          'clash://install-config?url=not-a-url',
          'clash://open-profile?url=https://example.com/a.yaml',
          'other://install-config?url=https://example.com/a.yaml',
          'lox://oauth/callback?code=abc123',
          'lox://unknown?url=https://example.com/a.yaml',
        ]),
        isNull,
      );
    });

    test('accepts a proxy share link', () {
      expect(
        profileUrlFromQrCodes([
          'plain text',
          'vmess://eyJhZGQiOiIxLjIuMy40In0=',
        ]),
        'vmess://eyJhZGQiOiIxLjIuMy40In0=',
      );
      expect(
        profileUrlFromQrCodes([
          'clash://install-config?url=${Uri.encodeQueryComponent('ss://abc@1.2.3.4:443#n')}',
        ]),
        'ss://abc@1.2.3.4:443#n',
      );
    });

    test('returns the first code that carries a profile url', () {
      expect(
        profileUrlFromQrCodes([
          'plain text',
          'flclash://install-config?url=https://example.com/first.yaml',
          'https://example.com/second.yaml',
        ]),
        'https://example.com/first.yaml',
      );
    });
  });

  test('the import prompt shows where a link points and no credential', () {
    const labels = {
      'https://a.test/a.yaml': 'https://a.test/a.yaml',
      'https://a.test:8443/sub?id=1&key=SECRET': 'https://a.test:8443/sub',
      'https://a.test/sub?sid=SECRET#SECRET': 'https://a.test/sub',
      'https://a.test/s?url=100%': 'https://a.test/s',
      'https://user:SECRET@a.test/sub': 'https://a.test/sub',
      'https://user:SEC@RET@a.test/sub': 'https://a.test/sub',
      'http://[::1]:80/sub?token=SECRET': 'http://[::1]/sub',
      'trojan://SECRET@a.test:443?sni=b#node': 'trojan://a.test:443',
      'vless://SECRET@[2001:db8::1]:443': 'vless://[2001:db8::1]:443',
      'ss://U0VDUkVUOnBhc3NAMS4yLjMuNDo4Mzg4#a@b': 'ss://…',
      'vmess://eyJpZCI6IlNFQ1JFVCJ9': 'vmess://…',
      'trojan://SEC/RET@a.test:443': 'trojan://…',
      'hysteria://a.test:443?auth=SECRET': 'hysteria://…',
      'trojan://SEC%RET@a.test:443': 'trojan://a.test:443',
    };
    for (final MapEntry(key: url, value: label) in labels.entries) {
      final route = linkRouteOf(
        Uri(scheme: 'lox', host: 'import', queryParameters: {'url': url}),
      );
      expect(route, isA<LinkImportRoute>(), reason: url);
      expect(importLinkLabel((route! as LinkImportRoute).url), label);
    }
  });
}
