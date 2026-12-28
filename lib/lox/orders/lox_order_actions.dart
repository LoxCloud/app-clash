import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LoxChangeOutcome {
  done,

  notSynced,

  /// The answer was lost, so the change may or may not have been made.
  unconfirmed,
}

class LoxOrderActions {
  const LoxOrderActions(this._ref);

  final Ref _ref;

  Future<LoxChangeOutcome> resetSubscription(
    String orderId, {
    required bool resetCredentials,
  }) => _change('ClientService', 'ResetOrderSubscriptionPassword', {
    'orderId': orderId,
    'resetUuid': resetCredentials,
  });

  /// The backend refuses an empty [name].
  Future<LoxChangeOutcome> rename(String orderId, String name) => _change(
    'ProxyOrderService',
    'UpdateProxyOrderComment',
    {'orderId': orderId, 'comment': name},
  );

  Future<LoxChangeOutcome> _change(
    String service,
    String method,
    Map<String, Object?> body,
  ) async {
    var confirmed = true;
    try {
      await _ref.read(loxSessionApiProvider).callOnce(service, method, body);
    } on LoxRpcException catch (error) {
      if (!error.isOutcomeUnknown) rethrow;
      confirmed = false;
    }
    await _ref.read(loxOrderStateProvider.notifier).resync();
    if (!confirmed) return LoxChangeOutcome.unconfirmed;
    return _ref.read(loxOrderStateProvider).error == null
        ? LoxChangeOutcome.done
        : LoxChangeOutcome.notSynced;
  }
}

final loxOrderActionsProvider = Provider<LoxOrderActions>(LoxOrderActions.new);
