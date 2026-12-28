import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/lox/redact.dart';
import 'package:fl_clash/lox/rpc_exception.dart';

String loxErrorText(LoxRpcException error) {
  final l10n = currentAppLocalizations;
  if (error.isTransportFailure) return l10n.loxNewsUnreachable;
  return switch (error.connectCode) {
    LoxConnectCode.unauthenticated => l10n.loxSessionEnded,
    LoxConnectCode.resourceExhausted => l10n.loxRateLimited,
    _ => switch (redactLoxSecrets(error.message).trim()) {
      '' => l10n.loxRequestFailed,
      final message => message,
    },
  };
}
