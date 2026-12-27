import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api_base_url.dart';
import 'proto_json.dart';
import 'rpc_exception.dart';
import 'transport.dart';

/// A response body together with the headers it came with.
final class LoxFetchedBytes {
  const LoxFetchedBytes({required this.bytes, required this.headers});

  final Uint8List bytes;
  final Headers headers;

  /// The first value of [name], or null.
  String? header(String name) => headers.value(name);
}

/// Answers a rejected call with a new access token, or null to give up.
///
/// Stage 3 supplies this: one in-flight refresh shared by every caller, which
/// the backend's one-shot refresh token rotation makes mandatory.
typedef LoxAuthRefresh = Future<String?> Function();

/// A client for the LoxCloud Connect RPC v2 API.
///
/// Every call is `POST <base>/api/rpc/<package>.<Service>/<Method>` with a
/// Connect JSON body. The transport is [LoxTransportStack], which goes DIRECT
/// first and only falls back to the Core's proxy when the connection itself
/// failed — so a dead node cannot lock a user out of their account.
final class LoxApiClient {
  LoxApiClient({
    required Uri baseUrl,
    LoxClientMetadataProvider? metadata,
    LoxProxyResolver? proxyResolver,
    LoxAuthRefresh? refresh,
    Duration connectTimeout = const Duration(seconds: 10),
    Duration receiveTimeout = const Duration(seconds: 20),
  }) : baseUrl = resolveApiBaseUrl(runtime: baseUrl),
       _metadata = metadata,
       _refresh = refresh,
       _stack = LoxTransportStack(
         options: BaseOptions(
           connectTimeout: connectTimeout,
           receiveTimeout: receiveTimeout,
           sendTimeout: connectTimeout,
           responseType: ResponseType.json,
           // A 4xx is an answer, not an exception: the error body is what
           // carries the Connect code and the business code.
           validateStatus: (status) => status != null && status < 500,
         ),
         proxyResolver: proxyResolver,
       );

  /// The normalised base, without a trailing slash.
  final Uri baseUrl;

  final LoxClientMetadataProvider? _metadata;
  final LoxAuthRefresh? _refresh;
  final LoxTransportStack _stack;

  /// The transport the last finished attempt used, for diagnostics.
  ValueListenable<LoxTransport?> get lastTransport => _lastTransport;
  final _lastTransport = ValueNotifier<LoxTransport?>(null);

  /// Whether a direct failure could fall back to the Core's proxy right now.
  bool get canFallBackToProxy => _stack.canFallBack;

  /// Calls [service]/[method], returning the decoded JSON body.
  ///
  /// [service] is the fully qualified name the backend registers, such as
  /// `api.v1.AuthService`. [accessToken] is sent as a bearer token when given.
  /// On `unauthenticated` — or an `invalid_argument` that means an expired
  /// refresh token — [refresh] is asked once for a new token and the call is
  /// retried exactly once, so a retry loop cannot spin.
  ///
  /// [allowRefresh] must be false for the auth calls themselves. `RefreshToken`
  /// is the call that *performs* a refresh, so letting it trigger one would have
  /// it wait on the very future it is inside — a permanent deadlock the moment
  /// the backend answers `unauthenticated`, which is exactly when a session has
  /// to be torn down. `Auth` and `Logout` take no refresh for the same reason:
  /// neither has a token to renew.
  Future<Map<String, Object?>> unary(
    String service,
    String method, {
    Map<String, Object?> body = const {},
    String? accessToken,
    Map<String, String> headers = const {},
    bool allowRefresh = true,
  }) async {
    try {
      return await _send(
        service,
        method,
        body: body,
        accessToken: accessToken,
        headers: headers,
      );
    } on LoxRpcException catch (error) {
      final refresh = _refresh;
      if (!allowRefresh || refresh == null || !_shouldRefresh(error)) {
        rethrow;
      }
      final renewed = await refresh();
      if (renewed == null) rethrow;
      // Exactly one retry: a hook that hands back a token the server still
      // rejects must surface that, not loop.
      return _send(
        service,
        method,
        body: body,
        accessToken: renewed,
        headers: headers,
      );
    }
  }

  /// Calls [service]/[method] and returns the raw bytes, for a streamed answer.
  ///
  /// The same transport rules as [unary]; kept separate so a subscription fetch
  /// does not have to decode JSON to reuse the DIRECT-first behaviour.
  Future<Uint8List> fetchBytes(
    Uri url, {
    Map<String, String> headers = const {},
  }) async => (await fetchBytesWithHeaders(url, headers: headers)).bytes;

  /// Fetches [url] and keeps the response headers.
  ///
  /// A subscription's traffic and expiry arrive in `Subscription-Userinfo`, not
  /// in the body, so a caller that only wants bytes uses [fetchBytes] and one
  /// that needs that header uses this.
  Future<LoxFetchedBytes> fetchBytesWithHeaders(
    Uri url, {
    Map<String, String> headers = const {},
  }) async {
    final merged = mergeMetadata(_metadata, headers);
    final response = await _stack.send((client, used) async {
      try {
        return await client.getUri<List<int>>(
          url,
          options: Options(responseType: ResponseType.bytes, headers: merged),
        );
      } on DioException catch (error) {
        throw loxExceptionFromDio(error);
      } finally {
        _lastTransport.value = used;
      }
    });
    final status = response.statusCode ?? 0;
    if (status >= 400) {
      throw loxExceptionFromResponse(
        statusCode: status,
        headers: response.headers,
        data: response.data,
      );
    }
    return LoxFetchedBytes(
      bytes: Uint8List.fromList(response.data ?? const []),
      headers: response.headers,
    );
  }

  /// The URL [service]/[method] is called at, for logs and for tests.
  Uri endpointOf(String service, String method) =>
      baseUrl.replace(path: '/api/rpc/$service/$method');

  Future<Map<String, Object?>> _send(
    String service,
    String method, {
    required Map<String, Object?> body,
    required String? accessToken,
    required Map<String, String> headers,
  }) async {
    final url = endpointOf(service, method);
    final merged = <String, String>{
      ...mergeMetadata(_metadata, headers),
      HttpHeaders.contentTypeHeader: ContentType.json.mimeType,
      HttpHeaders.acceptHeader: ContentType.json.mimeType,
      if (accessToken != null && accessToken.isNotEmpty)
        HttpHeaders.authorizationHeader: 'Bearer $accessToken',
    };
    final response = await _stack.send((client, used) async {
      try {
        return await client.postUri<Object?>(
          url,
          data: body,
          options: Options(headers: merged),
        );
      } on DioException catch (error) {
        throw loxExceptionFromDio(error);
      } finally {
        _lastTransport.value = used;
      }
    });
    final status = response.statusCode ?? 0;
    final data = response.data;
    if (status >= 400) {
      throw loxExceptionFromResponse(
        statusCode: status,
        headers: response.headers,
        data: data,
      );
    }
    if (data is Map<String, Object?>) {
      return data;
    }
    if (data is Map<Object?, Object?>) {
      return {for (final MapEntry(:key, :value) in data.entries) '$key': value};
    }
    // A 200 with an empty body is a valid empty message; anything else is a
    // server that answered something unexpected, which is worth reporting.
    if (data == null || (data is String && data.trim().isEmpty)) {
      return const {};
    }
    throw LoxRpcException(
      connectCode: LoxConnectCode.internal,
      message: 'the response was not a JSON object',
      httpStatus: status,
    );
  }

  /// Whether [error] is worth a refresh, rather than a plain rejection.
  ///
  /// A missing or expired access token arrives as `unauthenticated`. The
  /// backend also answers a used-up refresh token with `invalid_argument`, and
  /// that must *not* trigger another refresh — it is the end of the session, not
  /// a renewal.
  bool _shouldRefresh(LoxRpcException error) {
    if (error.isTransportFailure) return false;
    if (error.connectCode == LoxConnectCode.unauthenticated) return true;
    return false;
  }

  void close() => _stack.close();
}

/// Reads an `int64` from a decoded body, for callers that do not want to import
/// the proto helpers themselves.
int? loxInt64(Map<String, Object?> body, String field) =>
    protoInt64(body[field]);

/// Reads a nested message from a decoded body.
Map<String, Object?> loxMessage(Map<String, Object?> body, String field) =>
    protoMessage(body[field]);

/// Reads a repeated field from a decoded body.
List<Object?> loxList(Map<String, Object?> body, String field) =>
    protoList(body[field]);
