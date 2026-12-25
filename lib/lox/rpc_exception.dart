import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import 'proto_json.dart';

/// The Connect error codes a LoxCloud backend can answer with.
///
/// Kept as the wire strings rather than an enum: an unknown code from a newer
/// backend must survive to the caller instead of becoming `unknown`, and the
/// string is what a log line and a bug report want to show anyway.
abstract final class LoxConnectCode {
  static const cancelled = 'canceled';
  static const unknown = 'unknown';
  static const invalidArgument = 'invalid_argument';
  static const deadlineExceeded = 'deadline_exceeded';
  static const notFound = 'not_found';
  static const alreadyExists = 'already_exists';
  static const permissionDenied = 'permission_denied';
  static const resourceExhausted = 'resource_exhausted';
  static const failedPrecondition = 'failed_precondition';
  static const aborted = 'aborted';
  static const outOfRange = 'out_of_range';
  static const unimplemented = 'unimplemented';
  static const internal = 'internal';
  static const unavailable = 'unavailable';
  static const dataLoss = 'data_loss';
  static const unauthenticated = 'unauthenticated';
}

/// The `google.rpc.ErrorInfo` domain LoxCloud's backend stamps.
const loxErrorInfoDomain = 'go.orx.me/lox';

/// A failed LoxCloud API call, parsed into the parts a caller acts on.
///
/// [bizCode] is the business code the backend adds alongside the Connect one,
/// and is what distinguishes "wrong password" from "token expired" when both
/// arrive as `invalid_argument` / `unauthenticated`.
final class LoxRpcException implements Exception {
  const LoxRpcException({
    required this.connectCode,
    required this.message,
    this.bizCode,
    this.httpStatus,
    this.errorReason,
    this.errorDomain,
    this.isTransportFailure = false,
    this.isAuthFailure = false,
    this.cause,
  });

  /// One of the [LoxConnectCode] values, or whatever a newer backend sent.
  final String connectCode;

  /// The backend's message. Already safe: unknown errors are redacted to
  /// `internal error` server-side.
  final String message;

  /// The business code, from `X-Biz-Code` or `google.rpc.ErrorInfo`.
  final int? bizCode;

  final int? httpStatus;

  /// `google.rpc.ErrorInfo.reason`, such as `BIZ_1002`.
  final String? errorReason;

  /// `google.rpc.ErrorInfo.domain`, normally [loxErrorInfoDomain].
  final String? errorDomain;

  /// True when nothing came back at all: DNS, connect, TLS or a timeout.
  final bool isTransportFailure;

  /// True when the caller should treat the session as over.
  ///
  /// The backend answers an expired or already-rotated refresh token with
  /// `invalid_argument`, not `unauthenticated`, so both count.
  final bool isAuthFailure;

  /// The underlying failure, if any. Its own `toString` is never included in
  /// [toString], because it can carry a request URI.
  final Object? cause;

  /// The RPC path, kept out of [toString] but useful when logging deliberately.
  String get describe =>
      'LoxRpcException($connectCode, bizCode: $bizCode, http: $httpStatus)';

  @override
  String toString() {
    final parts = [
      'LoxRpcException',
      connectCode,
      if (bizCode != null) 'bizCode: $bizCode',
      if (httpStatus != null) 'http: $httpStatus',
      if (isTransportFailure) 'transport',
      if (isAuthFailure) 'auth',
      if (message.isNotEmpty) redactLoxSecrets(message),
    ];
    return parts.join(', ');
  }
}

/// Parses whatever a failed call produced into a [LoxRpcException].
///
/// Handles, in the order the backend can produce them: a Connect JSON body with
/// `code` / `message` / `details`; a body that is JSON but not Connect-shaped;
/// a body that is not JSON at all; and a transport failure with no response.
LoxRpcException loxExceptionFromDio(DioException error) {
  final response = error.response;
  if (response == null) {
    return LoxRpcException(
      connectCode: _codeForTransport(error.type),
      message: _transportMessage(error.type),
      isTransportFailure: true,
      cause: error,
    );
  }
  final parsed = loxExceptionFromResponse(
    statusCode: response.statusCode,
    headers: response.headers,
    data: response.data,
  );
  return LoxRpcException(
    connectCode: parsed.connectCode,
    message: parsed.message,
    bizCode: parsed.bizCode,
    httpStatus: parsed.httpStatus,
    errorReason: parsed.errorReason,
    errorDomain: parsed.errorDomain,
    isAuthFailure: parsed.isAuthFailure,
    cause: error,
  );
}

/// Parses a response body and headers, whether or not Dio raised.
///
/// Exposed because a 200 can still be an error body when a proxy answers, and
/// because the tests read it directly.
LoxRpcException loxExceptionFromResponse({
  required int? statusCode,
  required Headers headers,
  required Object? data,
}) {
  final body = _decodeBody(data);
  final connectCode = protoString(body['code']);
  final message = protoString(body['message']);
  final headerBizCode = _bizCodeFromHeaders(headers);
  final info = _errorInfo(body['details']);
  final bizCode = headerBizCode ?? info.bizCode;
  final code =
      connectCode ?? _codeForStatus(statusCode) ?? LoxConnectCode.unknown;
  return LoxRpcException(
    connectCode: code,
    message: message ?? (statusCode == null ? '' : 'HTTP $statusCode'),
    bizCode: bizCode,
    httpStatus: statusCode,
    errorReason: info.reason,
    errorDomain: info.domain,
    isAuthFailure:
        code == LoxConnectCode.unauthenticated ||
        code == LoxConnectCode.permissionDenied,
  );
}

Map<String, Object?> _decodeBody(Object? data) {
  return switch (data) {
    final Map<String, Object?> map => map,
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) '$key': value,
    },
    final String text when text.trim().isNotEmpty => _tryJson(text),
    _ => const {},
  };
}

Map<String, Object?> _tryJson(String text) {
  try {
    final decoded = json.decode(text);
    return decoded is Map<String, Object?> ? decoded : const {};
  } on FormatException {
    return const {};
  }
}

int? _bizCodeFromHeaders(Headers headers) {
  final raw = headers.value('x-biz-code');
  if (raw == null) return null;
  return int.tryParse(raw.trim());
}

typedef _ErrorInfo = ({int? bizCode, String? reason, String? domain});

/// Reads `google.rpc.ErrorInfo` out of a Connect `details` list.
///
/// Connect JSON sends each detail as `{type, value, debug}`, where `value` is
/// base64 of the encoded message and `debug` is the decoded form when the
/// server could produce it. Both are read: `debug` first because it needs no
/// protobuf decoder, then `value` in case a server sends only that.
_ErrorInfo _errorInfo(Object? details) {
  for (final detail in protoList(details)) {
    final map = protoMessage(detail);
    if (protoString(map['type']) != 'google.rpc.ErrorInfo') continue;
    final debug = protoMessage(map['debug']);
    final fromDebug = _infoFromMap(debug);
    if (fromDebug.bizCode != null ||
        fromDebug.reason != null ||
        fromDebug.domain != null) {
      return fromDebug;
    }
    final fromValue = _infoFromValue(protoString(map['value']));
    if (fromValue != null) return fromValue;
  }
  return (bizCode: null, reason: null, domain: null);
}

_ErrorInfo _infoFromMap(Map<String, Object?> map) {
  final metadata = protoMessage(map['metadata']);
  final reason = protoString(map['reason']);
  return (
    bizCode: _bizCodeOf(protoString(metadata['code']) ?? reason),
    reason: reason,
    domain: protoString(map['domain']),
  );
}

/// Reads the base64 `value`, which is a length-delimited ErrorInfo message.
///
/// Only the fields this client needs are decoded — `reason`, `domain` and
/// `metadata.code` — so no protobuf runtime is pulled in for three strings.
_ErrorInfo? _infoFromValue(String? value) {
  if (value == null || value.isEmpty) return null;
  final List<int> bytes;
  try {
    bytes = base64.decode(value);
  } on FormatException {
    return null;
  }
  final fields = _readProtoStrings(bytes);
  // google.rpc.ErrorInfo: reason = 1, domain = 2, metadata = 3.
  final reason = fields.strings[1];
  final domain = fields.strings[2];
  final metadata = fields.messages[3];
  return (
    bizCode: _bizCodeOf(_metadataCode(metadata) ?? reason),
    reason: reason,
    domain: domain,
  );
}

/// Pulls the `code` out of an ErrorInfo `metadata` map.
///
/// A map is repeated `{1: key, 2: value}` submessages, so each entry is read
/// and the one whose key is `code` answers.
String? _metadataCode(List<List<int>>? entries) {
  if (entries == null) return null;
  for (final entry in entries) {
    final fields = _readProtoStrings(entry);
    if (fields.strings[1] == 'code') return fields.strings[2];
  }
  return null;
}

typedef _ProtoStrings = ({
  Map<int, String> strings,
  Map<int, List<List<int>>> messages,
});

/// A minimal protobuf reader for the string and message fields ErrorInfo uses.
_ProtoStrings _readProtoStrings(List<int> bytes) {
  final strings = <int, String>{};
  final messages = <int, List<List<int>>>{};
  var index = 0;
  while (index < bytes.length) {
    final (key, nextKey) = _readVarint(bytes, index);
    if (key == null || nextKey == null) break;
    index = nextKey;
    final field = key >> 3;
    final wire = key & 0x7;
    switch (wire) {
      case 0:
        final (_, next) = _readVarint(bytes, index);
        if (next == null) return (strings: strings, messages: messages);
        index = next;
      case 2:
        final (length, nextLength) = _readVarint(bytes, index);
        if (length == null || nextLength == null) {
          return (strings: strings, messages: messages);
        }
        final end = nextLength + length;
        if (end > bytes.length) return (strings: strings, messages: messages);
        final chunk = bytes.sublist(nextLength, end);
        if (field == 3) {
          (messages[field] ??= []).add(chunk);
        } else if (field == 1 || field == 2) {
          strings[field] = utf8.decode(chunk, allowMalformed: true);
        }
        index = end;
      case 5:
        index += 4;
      case 1:
        index += 8;
      default:
        return (strings: strings, messages: messages);
    }
  }
  return (strings: strings, messages: messages);
}

(int?, int?) _readVarint(List<int> bytes, int start) {
  var result = 0;
  var shift = 0;
  var index = start;
  while (index < bytes.length) {
    final byte = bytes[index++];
    result |= (byte & 0x7f) << shift;
    if (byte & 0x80 == 0) return (result, index);
    shift += 7;
    if (shift > 63) return (null, null);
  }
  return (null, null);
}

int? _bizCodeOf(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  final digits = trimmed.startsWith('BIZ_')
      ? trimmed.substring('BIZ_'.length)
      : trimmed;
  return int.tryParse(digits);
}

String? _codeForStatus(int? status) {
  return switch (status) {
    HttpStatus.badRequest => LoxConnectCode.invalidArgument,
    HttpStatus.unauthorized => LoxConnectCode.unauthenticated,
    HttpStatus.forbidden => LoxConnectCode.permissionDenied,
    HttpStatus.notFound => LoxConnectCode.unimplemented,
    HttpStatus.tooManyRequests => LoxConnectCode.unavailable,
    HttpStatus.badGateway ||
    HttpStatus.serviceUnavailable ||
    HttpStatus.gatewayTimeout => LoxConnectCode.unavailable,
    _ => null,
  };
}

String _codeForTransport(DioExceptionType type) {
  return switch (type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout => LoxConnectCode.deadlineExceeded,
    DioExceptionType.connectionError => LoxConnectCode.unavailable,
    DioExceptionType.badCertificate => LoxConnectCode.unavailable,
    _ => LoxConnectCode.unknown,
  };
}

String _transportMessage(DioExceptionType type) {
  return switch (type) {
    DioExceptionType.connectionTimeout => 'connection timed out',
    DioExceptionType.sendTimeout => 'request timed out while sending',
    DioExceptionType.receiveTimeout => 'timed out waiting for the response',
    DioExceptionType.connectionError => 'could not reach the server',
    DioExceptionType.badCertificate => 'the server certificate was refused',
    _ => 'the request failed',
  };
}

/// Removes anything that looks like a credential from [text].
///
/// Applied to every message this file surfaces, because a URI in a server
/// error, a proxy answer or a redirect can carry a `passwd=` query parameter or
/// a bearer token, and this text ends up in logs and bug reports.
String redactLoxSecrets(String text) {
  var out = text;
  for (final pattern in _secretPatterns) {
    out = out.replaceAll(pattern, _redacted);
  }
  return out;
}

const _redacted = '«redacted»';

final _secretPatterns = <RegExp>[
  // Any query parameter named like a secret, whatever its value.
  RegExp(
    r'([?&](?:passwd|password|pass|pwd|token|access_token|refresh_token|'
    r'accessToken|refreshToken|key|api_key|apikey|secret)=)[^&#\s]*',
    caseSensitive: false,
  ),
  // An Authorization header value, in either the header or a log line.
  RegExp(
    r'(authorization\s*[:=]\s*)(bearer\s+)?[^\s,;"'
    "'"
    r']+',
    caseSensitive: false,
  ),
  RegExp(r'\b(bearer)\s+[A-Za-z0-9._~+/=-]{8,}', caseSensitive: false),
  // A JWT, which a refresh or access token is.
  RegExp(r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b'),
];
