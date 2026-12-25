import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A local HTTP server a test can point the client at.
///
/// Every test in this file needs a *real* socket: the whole point is that the
/// request left the process the way the client said it would, which a mocked
/// adapter cannot show.
final class LoxTestServer {
  LoxTestServer._(this._server);

  final HttpServer _server;
  final requests = <CapturedRequest>[];
  final _handlers = <LoxRouteHandler>[];

  /// The Authorization header of the request being dispatched, so a handler
  /// predicate can decide on it.
  String? _lastAuthorization;

  static Future<LoxTestServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final harness = LoxTestServer._(server);
    unawaited(harness._listen());
    return harness;
  }

  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}');

  int get port => _server.port;

  /// Answers requests whose path matches [matches]; the first match wins.
  void on(
    bool Function(Uri uri) matches,
    FutureOr<void> Function(HttpRequest request, CapturedRequest captured)
    handler,
  ) {
    _handlers.add((uri: matches, handle: handler));
  }

  /// Answers 401 to any `/api/rpc/` request that does not carry
  /// `Bearer [token]`.
  ///
  /// The predicate inspects the live request, so an authorized request simply
  /// does not match and reaches the handler registered after this one. Register
  /// it before the routes it guards.
  void requireBearer(String token) {
    _handlers.add((
      uri: (uri) =>
          uri.path.startsWith('/api/rpc/') &&
          _lastAuthorization != 'Bearer $token',
      handle: (request, _) {
        request.response.statusCode = 401;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          '{"code":"unauthenticated","message":"token is required"}',
        );
      },
    ));
  }

  /// Forgets every handler and request, so a test can re-serve a different
  /// answer for the same path — the first matching handler wins, so stacking a
  /// second `on` for one path would keep answering with the first.
  void reset() {
    _handlers.clear();
    requests.clear();
  }

  /// Answers every request with [body] as JSON at [status].
  void json(
    Object? body, {
    int status = 200,
    Map<String, String> headers = const {},
  }) {
    on((_) => true, (request, _) {
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      for (final MapEntry(:key, :value) in headers.entries) {
        request.response.headers.set(key, value);
      }
      request.response.write(jsonEncode(body));
    });
  }

  Future<void> _listen() async {
    await for (final request in _server) {
      final body = await utf8.decoder.bind(request).join();
      final captured = CapturedRequest(
        method: request.method,
        uri: request.uri,
        headers: request.headers,
        body: body,
      );
      requests.add(captured);
      _lastAuthorization = captured.header('authorization');
      final handler = _handlers
          .where((candidate) => candidate.uri(request.uri))
          .firstOrNull;
      if (handler == null) {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('no handler');
      } else {
        await handler.handle(request, captured);
      }
      await request.response.close();
    }
  }

  Future<void> close() => _server.close(force: true);
}

typedef LoxRouteHandler = ({
  bool Function(Uri uri) uri,
  FutureOr<void> Function(HttpRequest request, CapturedRequest captured) handle,
});

/// One request as the server saw it.
final class CapturedRequest {
  const CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.body,
  });

  final String method;
  final Uri uri;
  final HttpHeaders headers;
  final String body;

  Map<String, Object?> get json => jsonDecode(body) as Map<String, Object?>;

  String? header(String name) => headers.value(name);

  /// Whether the request arrived through a proxy, which dart:io marks with an
  /// absolute-form request target and a Proxy-Authorization header.
  bool get wentThroughProxy =>
      uri.toString().startsWith('http://') ||
      header('proxy-authorization') != null;
}

/// A TCP listener that accepts a connection and then never answers.
///
/// Used to make a connection that hangs, so the client's timeout is what ends
/// it rather than the server.
final class BlackHoleServer {
  BlackHoleServer._(this._server);

  final ServerSocket _server;
  final _sockets = <Socket>[];

  static Future<BlackHoleServer> start() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final hole = BlackHoleServer._(server);
    server.listen(hole._sockets.add);
    return hole;
  }

  int get port => _server.port;

  Future<void> close() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await _server.close();
  }
}

/// A port nothing is listening on, for a connection that is refused.
Future<int> closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// The bytes of a `google.rpc.ErrorInfo`, for the base64 `value` a Connect
/// error carries when the server sends no `debug` form.
Uint8List encodeErrorInfo({
  required String reason,
  String domain = 'go.orx.me/lox',
  Map<String, String> metadata = const {},
}) {
  final out = BytesBuilder();
  void writeString(int field, String value) {
    final bytes = utf8.encode(value);
    out.add(_varint(field << 3 | 2));
    out.add(_varint(bytes.length));
    out.add(bytes);
  }

  writeString(1, reason);
  writeString(2, domain);
  for (final MapEntry(:key, :value) in metadata.entries) {
    final entry = BytesBuilder();
    void entryField(int field, String text) {
      final bytes = utf8.encode(text);
      entry.add(_varint(field << 3 | 2));
      entry.add(_varint(bytes.length));
      entry.add(bytes);
    }

    entryField(1, key);
    entryField(2, value);
    final entryBytes = entry.takeBytes();
    out.add(_varint(3 << 3 | 2));
    out.add(_varint(entryBytes.length));
    out.add(entryBytes);
  }
  return out.takeBytes();
}

List<int> _varint(int value) {
  final out = <int>[];
  var remaining = value;
  while (remaining > 0x7f) {
    out.add(remaining & 0x7f | 0x80);
    remaining >>= 7;
  }
  out.add(remaining);
  return out;
}
