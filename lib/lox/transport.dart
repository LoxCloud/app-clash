import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'rpc_exception.dart';

/// Which way a request left the machine.
enum LoxTransport {
  /// Straight out, whatever the Core is doing.
  direct,

  /// Through the Core's local proxy, after [LoxTransport.direct] failed.
  proxy,
}

/// Where the proxy fallback points, and whether it may be used at all.
final class LoxProxyTarget {
  const LoxProxyTarget({
    required this.host,
    required this.port,
    this.credential = '',
  });

  final String host;
  final int port;

  /// The `user:password` the Core expects, or empty when it wants none.
  final String credential;

  /// The `findProxy` string the Core's mixed listener answers.
  ///
  /// dart:io embeds this in a `Proxy-Authorization` header, so the credential
  /// never reaches a log line here.
  String get findProxy =>
      'PROXY ${credential.isEmpty ? '' : '$credential@'}$host:$port';

  @override
  String toString() => 'LoxProxyTarget($host:$port)';
}

/// Decides, per request, whether the fallback may be used and where it goes.
///
/// Returns null to forbid the fallback — the default, so a build with nothing
/// wired up never silently routes account traffic through a proxy the user did
/// not enable.
typedef LoxProxyResolver = LoxProxyTarget? Function();

/// Builds the [HttpClient] a [LoxTransport.direct] request runs on.
///
/// The `HttpOverrides.current` of the calling zone is shadowed for the whole
/// construction and use of the client, so `new HttpClient()` here is the real
/// dart:io client even while `HttpOverrides.global` is `FlClashHttpOverrides`
/// and the app is connected. Two things are then pinned on it:
///
/// - `findProxy` returns `DIRECT` unconditionally, so no request can be handed
///   to the Core's proxy no matter what the global overrides would have said.
/// - `badCertificateCallback` refuses, so TLS stays strict: this client carries
///   credentials, and `FlClashHttpOverrides` relaxes certificates when the user
///   turns the check off, which must not apply here.
HttpClient createDirectHttpClient() => _underRealHttpClient(() {
  return HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..badCertificateCallback = ((_, _, _) => false);
});

/// Builds the [HttpClient] a [LoxTransport.proxy] request runs on, or null
/// when [target] is not usable.
HttpClient? createProxyHttpClient(LoxProxyTarget? target) {
  if (target == null) return null;
  return _underRealHttpClient(() {
    return HttpClient()
      ..findProxy = ((_) => target.findProxy)
      ..badCertificateCallback = ((_, _, _) => false);
  });
}

/// Runs [body] where `HttpOverrides.current` is not the app's.
///
/// `HttpOverrides.current` reads a zone value before the global, and the base
/// `HttpOverrides.createHttpClient` builds the real client, so an override that
/// only defers to its superclass is the same as no override at all. That is the
/// seam: the zone shadows the global for exactly this body.
T _underRealHttpClient<T>(T Function() body) =>
    HttpOverrides.runWithHttpOverrides(body, _PassthroughHttpOverrides());

/// An override that adds nothing, which leaves `HttpClient` untouched.
final class _PassthroughHttpOverrides extends HttpOverrides {}

/// The two clients a [LoxTransport.direct]-first call may use, and the rule for
/// when to fall back.
///
/// Built once and reused: a [Dio] owns connection pools, and rebuilding it per
/// request would throw away keep-alive on every login.
final class LoxTransportStack {
  LoxTransportStack({
    required BaseOptions options,
    LoxProxyResolver? proxyResolver,
  }) : _proxyResolver = proxyResolver,
       direct = Dio(options)..httpClientAdapter = _directAdapter(),
       proxy = Dio(options)..httpClientAdapter = _proxyAdapter();

  final LoxProxyResolver? _proxyResolver;

  final Dio direct;
  final Dio proxy;

  static HttpClientAdapter _directAdapter() =>
      IOHttpClientAdapter(createHttpClient: createDirectHttpClient);

  static HttpClientAdapter _proxyAdapter() => _ProxyAdapter();

  /// Whether a fallback would even be attempted, for the caller's logging.
  bool get canFallBack => _proxyResolver?.call() != null;

  /// Sends [request] DIRECT first, then through the proxy if — and only if —
  /// the direct attempt failed at the transport layer.
  ///
  /// [send] receives the client to use. It must be safe to call twice: the
  /// fallback is a retry, and the caller's request body must be re-sendable.
  ///
  /// A failure counts as transport-level when it is a [DioException] of a
  /// connection kind, or a [LoxRpcException] the caller already marked
  /// [LoxRpcException.isTransportFailure]. The second form exists because the
  /// caller converts the Dio error while it still holds the response headers,
  /// which is where the Connect code and `X-Biz-Code` live; classifying here
  /// from the raw Dio type would lose that.
  Future<T> send<T>(
    Future<T> Function(Dio client, LoxTransport used) send,
  ) async {
    try {
      return await send(direct, LoxTransport.direct);
    } on DioException catch (error) {
      if (!isTransportFailure(error)) rethrow;
      return _fallBack(send, original: error);
    } on LoxRpcException catch (error) {
      if (!error.isTransportFailure) rethrow;
      return _fallBack(send, original: error);
    }
  }

  Future<T> sendOn<T>(
    LoxTransport route,
    Future<T> Function(Dio client, LoxTransport used) send,
  ) => switch (route) {
    LoxTransport.direct => send(direct, LoxTransport.direct),
    LoxTransport.proxy => _fallBack(send),
  };

  Future<T> _fallBack<T>(
    Future<T> Function(Dio client, LoxTransport used) send, {
    Object? original,
  }) async {
    final target = _proxyResolver?.call();
    if (target == null) {
      // No proxy to try: the direct failure is the real answer, and replacing
      // it with a generic `unavailable` would lose what actually happened (a
      // timeout stays a timeout, a refused certificate stays one).
      if (original is DioException) throw original;
      if (original is LoxRpcException) throw original;
      throw const LoxRpcException(
        connectCode: LoxConnectCode.unavailable,
        message: 'could not reach the server, and no proxy is available',
        isTransportFailure: true,
        neverSent: true,
      );
    }
    // The old adapter owns a connection pool; close it before swapping so the
    // sockets it holds are not leaked on every fallback.
    final previous = proxy.httpClientAdapter;
    proxy.httpClientAdapter = _ProxyAdapter(target);
    if (previous is _ProxyAdapter) previous.close(force: true);
    return send(proxy, LoxTransport.proxy);
  }

  void close() {
    direct.close(force: true);
    proxy.close(force: true);
  }

  /// Whether [error] failed before any HTTP answer came back.
  ///
  /// A server that answered — 400, 401, 500, even a malformed body — is a
  /// reachable server. Retrying it through a proxy would only repeat the same
  /// answer, and for a 401 it would also re-send the token somewhere the user
  /// did not ask for. Only the failures that mean "nothing came back" count:
  /// connect timeout, connection error (DNS, refused, reset, TLS handshake),
  /// send timeout, and receive timeout on a connection that never delivered.
  static bool isTransportFailure(DioException error) {
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.connectionError ||
      DioExceptionType.badCertificate => true,
      DioExceptionType.badResponse ||
      DioExceptionType.cancel ||
      DioExceptionType.transformTimeout ||
      DioExceptionType.unknown => false,
    };
  }
}

/// Builds a proxy client per request, because the target can change between
/// them; a null target is a programming error the caller already guarded.
final class _ProxyAdapter implements HttpClientAdapter {
  _ProxyAdapter([this._target]);

  final LoxProxyTarget? _target;
  IOHttpClientAdapter? _inner;

  IOHttpClientAdapter _adapter() {
    return _inner ??= IOHttpClientAdapter(
      createHttpClient: () {
        final target = _target;
        if (target == null) {
          throw StateError('A proxy fallback ran without a proxy target');
        }
        return createProxyHttpClient(target)!;
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _adapter().fetch(options, requestStream, cancelFuture);

  @override
  void close({bool force = false}) {
    _inner?.close(force: force);
    _inner = null;
  }
}
