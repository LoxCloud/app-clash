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

  Future<LoxChangeOutcome> buy(int planId, {required int months}) => _change(
    'ProxyOrderService',
    'CreateProxyOrder',
    {'planId': planId, 'month': months},
    paid: true,
  );

  Future<LoxChangeOutcome> renew(
    String orderId, {
    required int months,
    required bool early,
  }) => _change(
    'ProxyOrderService',
    early ? 'SubmitEarlyRenewal' : 'RenewProxyOrder',
    {'orderId': orderId, 'month': months},
    paid: true,
  );

  Future<LoxUpgradePreview> previewUpgrade(String orderId, int planId) async {
    final preview = LoxUpgradePreview.fromResponse(
      await _ref.read(loxSessionApiProvider).call(
        'ProxyOrderService',
        'PreviewProxyOrderUpgrade',
        {'orderId': orderId, 'targetPlanId': '$planId'},
      ),
    );
    if (preview == null) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.internal,
        message: '',
      );
    }
    return preview;
  }

  Future<LoxChangeOutcome> upgrade(String orderId, String token) => _change(
    'ProxyOrderService',
    'SubmitProxyOrderUpgrade',
    {'orderId': orderId, 'token': token},
  );

  Future<LoxChangeOutcome> _change(
    String service,
    String method,
    Map<String, Object?> body, {
    bool paid = false,
  }) async {
    var confirmed = true;
    try {
      await _ref.read(loxSessionApiProvider).callOnce(service, method, body);
    } on LoxRpcException catch (error) {
      if (!error.isOutcomeUnknown) rethrow;
      confirmed = false;
    }
    if (paid) await _ref.read(loxAuthRepositoryProvider).loadUser();
    await _ref.read(loxOrderStateProvider.notifier).resync();
    if (!confirmed) return LoxChangeOutcome.unconfirmed;
    return _ref.read(loxOrderStateProvider).error == null
        ? LoxChangeOutcome.done
        : LoxChangeOutcome.notSynced;
  }
}

final loxOrderActionsProvider = Provider<LoxOrderActions>(LoxOrderActions.new);
