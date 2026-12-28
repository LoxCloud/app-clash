import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LoxSessionApi {
  const LoxSessionApi(this._ref);

  final Ref _ref;

  String? get _token =>
      _ref.read(loxAuthRepositoryProvider).session?.accessToken;

  Future<Map<String, Object?>> call(
    String service,
    String method, [
    Map<String, Object?> body = const {},
  ]) => _ref
      .read(loxApiClientProvider)
      .unary('api.v1.$service', method, body: body, accessToken: _token);

  Future<Map<String, Object?>> callOnce(
    String service,
    String method, [
    Map<String, Object?> body = const {},
  ]) => _ref
      .read(loxApiClientProvider)
      .unaryOnce('api.v1.$service', method, body: body, accessToken: _token);
}

final loxSessionApiProvider = Provider<LoxSessionApi>(LoxSessionApi.new);
