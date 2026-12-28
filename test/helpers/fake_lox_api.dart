import 'dart:async';

import 'package:fl_clash/lox/lox.dart';

typedef FakeLoxCall = ({String method, Map<String, Object?> body, bool once});

final class FakeLoxApi implements LoxSessionApi {
  FakeLoxApi([Map<String, FutureOr<Map<String, Object?>> Function()>? answers])
    : answers = {...?answers};

  final Map<String, FutureOr<Map<String, Object?>> Function()> answers;

  final calls = <FakeLoxCall>[];

  Iterable<FakeLoxCall> of(String method) =>
      calls.where((call) => call.method == method);

  Future<Map<String, Object?>> _answer(
    String method,
    Map<String, Object?> body, {
    required bool once,
  }) async {
    calls.add((method: method, body: body, once: once));
    return await answers[method]?.call() ?? const {};
  }

  @override
  Future<Map<String, Object?>> call(
    String service,
    String method, [
    Map<String, Object?> body = const {},
  ]) => _answer(method, body, once: false);

  @override
  Future<Map<String, Object?>> callOnce(
    String service,
    String method, [
    Map<String, Object?> body = const {},
  ]) => _answer(method, body, once: true);
}

const loxRefused = LoxRpcException(
  connectCode: LoxConnectCode.failedPrecondition,
  message: 'refused by the server',
  httpStatus: 400,
);

/// The call left, and no answer came back.
const loxAnswerLost = LoxRpcException(
  connectCode: LoxConnectCode.deadlineExceeded,
  message: 'timed out waiting for the response',
  isTransportFailure: true,
);
