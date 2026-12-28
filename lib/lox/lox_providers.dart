import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/api_base_url.dart';
import 'package:fl_clash/lox/client/client_config.dart';
import 'package:fl_clash/lox/lox_api_client.dart';
import 'package:fl_clash/lox/auth/lox_auth_providers.dart';
import 'package:fl_clash/lox/transport.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The API base URL this install uses.
///
/// Set from [preferences] at startup and edited by the login page. Held in a
/// notifier rather than mutated in place, so switching it rebuilds
/// [loxApiClientProvider] instead of changing a client other code already
/// holds.
final class LoxApiBaseUrl extends Notifier<Uri> {
  var _saved = false;
  List<Uri>? _untried;

  @override
  Uri build() => resolveApiBaseUrl();

  /// Whether the user chose the address, which nothing may then replace.
  bool get isSaved => _saved;

  /// Loads the saved value, if the user ever set one.
  Future<void> load() async {
    final saved = parseApiBaseUrl(await preferences.getLoxApiBaseUrl());
    if (saved == null) return;
    _saved = true;
    state = saved;
  }

  /// Saves [value] and switches to it. An empty value clears the override and
  /// returns to the build's own URL.
  ///
  /// Returns whether the value was accepted, so a form can show the error.
  Future<bool> set(String? value) async {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      await preferences.setLoxApiBaseUrl(null);
      _saved = false;
      _untried = null;
      state = resolveApiBaseUrl();
      return true;
    }
    final parsed = parseApiBaseUrl(trimmed);
    if (parsed == null) return false;
    await preferences.setLoxApiBaseUrl(parsed.toString());
    _saved = true;
    state = parsed;
    return true;
  }

  /// Moves on to the next endpoint the operator published, once each per
  /// launch, and back to the build's own when none of them answered either.
  Future<void> failOver() async {
    if (_saved) return;
    final own = resolveApiBaseUrl();
    final untried = _untried ??= [
      for (final uri in await readLoxApiEndpoints())
        if (uri != own) uri,
    ];
    if (!ref.mounted || _saved) return;
    state = untried.isEmpty ? own : untried.removeAt(0);
  }
}

final loxApiBaseUrlProvider = NotifierProvider<LoxApiBaseUrl, Uri>(
  LoxApiBaseUrl.new,
);

/// Whether the client may fall back to the Core's proxy when DIRECT fails.
///
/// On by default: the whole point of the fallback is that a broken route to the
/// API should not lock someone out. It stays a setting because sending account
/// traffic through a proxy is a choice a user may not want.
final class LoxProxyFallback extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) => state = value;
}

final loxProxyFallbackProvider = NotifierProvider<LoxProxyFallback, bool>(
  LoxProxyFallback.new,
);

/// Where the proxy fallback points: the Core's mixed listener, or null when it
/// is not running or the user turned the fallback off.
///
/// The transport calls this per request, so it reads live state — a Core that
/// stops between two calls simply stops being offered.
LoxProxyTarget? loxProxyTarget(Ref ref) =>
    ref.read(loxProxyFallbackProvider) ? loxRunningProxy(ref) : null;

/// The Core's mixed listener, whether or not the fallback may use it.
LoxProxyTarget? loxRunningProxy(Ref ref) {
  if (!ref.read(isStartProvider)) return null;
  if (ref.read(servicePausedProvider)) return null;
  final port = ref.read(
    patchClashConfigProvider.select((state) => state.mixedPort),
  );
  if (port <= 0 || port > 65535) return null;
  return LoxProxyTarget(
    host: localhost,
    port: port,
    credential: ref.read(hostCredentialProvider),
  );
}

/// The API client every LoxCloud feature shares.
///
/// Rebuilt when the base URL changes, so a URL edited on the login page takes
/// effect on the next call without a restart; the old client is disposed with
/// its connection pools.
///
/// Its refresh hook is the auth repository's single-flight refresh, so a
/// protected call that comes back 401 renews through the same lock every other
/// caller uses. That is what keeps the backend's one-shot refresh token from
/// being redeemed twice.
final Provider<LoxApiClient> loxApiClientProvider = Provider<LoxApiClient>((
  ref,
) {
  final client = LoxApiClient(
    baseUrl: ref.watch(loxApiBaseUrlProvider),
    metadata: () =>
        defaultClientMetadata(appVersion: globalState.packageInfo.version),
    proxyResolver: () => loxProxyTarget(ref),
    refresh: () async {
      final session = await ref.read(loxAuthRepositoryProvider).refresh();
      return session?.accessToken;
    },
  );
  ref.onDispose(client.close);
  return client;
});

/// Whether this install has a session to start from, read once at launch
/// without a request.
///
/// Null until the launch gate has answered: a test that mounts a page on its
/// own never runs the gate, and a page with no answer keeps the page it was
/// asked to show. A launch opens on the account page until this says someone
/// is signed in, and the page the app was asked for once it does. A sign-in
/// during the run counts, so the form that answered it gives way by itself.
///
/// Reading the keystore is the only work [load] does, so it never waits on the
/// network; a keystore that cannot be read answers false, and the account page
/// restores the session when it opens.
///
/// Not `final`: a widget test seeds a launch that never read a keystore.
class LoxSignedIn extends Notifier<bool?> {
  @override
  bool? build() {
    ref.listen(loxAuthStateProvider, (_, next) {
      if (next.value?.isLoggedIn ?? false) state = true;
    });
    return null;
  }

  Future<void> load() async {
    final session = await ref
        .read(loxAuthRepositoryProvider)
        .peekStoredSession();
    if (!ref.mounted || state == true) return;
    state = session != null;
  }
}

final loxSignedInProvider = NotifierProvider<LoxSignedIn, bool?>(
  LoxSignedIn.new,
);
