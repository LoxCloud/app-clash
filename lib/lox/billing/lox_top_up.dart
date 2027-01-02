import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the backend takes in one payment.
const loxMinTopUp = 1;
const loxMaxTopUp = 100000;

final _topUpPattern = RegExp(r'^\d{1,6}(?:[.,]\d{1,2})?$');

/// Null unless [text] is an amount the backend takes. A decimal keyboard types
/// a comma in some languages.
double? parseLoxTopUp(String text) {
  final trimmed = text.trim();
  if (!_topUpPattern.hasMatch(trimmed)) return null;
  final amount = double.parse(trimmed.replaceFirst(',', '.'));
  return amount >= loxMinTopUp && amount <= loxMaxTopUp ? amount : null;
}

final class LoxPayMethod {
  const LoxPayMethod({
    required this.id,
    required this.name,
    required this.vendor,
    this.method = '',
  });

  final int id;
  final String name;
  final String vendor;
  final String method;

  static LoxPayMethod? fromJson(Map<String, Object?> json) {
    final vendor = protoString(json['vendor']) ?? '';
    if (vendor.isEmpty) return null;
    final name = (protoString(json['name']) ?? '').trim();
    return LoxPayMethod(
      id: protoInt64(json['id']) ?? 0,
      name: name.isEmpty ? vendor : name,
      vendor: vendor,
      method: protoString(json['method']) ?? '',
    );
  }
}

enum LoxChargeStatus {
  pending('PAY_STATUS_PENDING'),
  paid('PAY_STATUS_SUCCESS'),
  failed('PAY_STATUS_FAILED'),
  refunded('PAY_STATUS_REFUND'),
  unknown('PAY_STATUS_UNSPECIFIED');

  const LoxChargeStatus(this.wireName);

  final String wireName;

  static LoxChargeStatus fromJson(Object? value) => values.firstWhere(
    (status) => status.wireName == value,
    orElse: () => unknown,
  );
}

final class LoxCharge {
  const LoxCharge({
    required this.id,
    required this.money,
    required this.status,
    this.methodId = 0,
    this.createdAt,
  });

  final int id;
  final double money;
  final LoxChargeStatus status;
  final int methodId;
  final DateTime? createdAt;

  static LoxCharge? fromJson(Map<String, Object?> json) {
    final id = protoInt64(json['id']);
    if (id == null) return null;
    return LoxCharge(
      id: id,
      money: switch (json['money']) {
        final num money => money.toDouble(),
        _ => 0,
      },
      status: LoxChargeStatus.fromJson(json['status']),
      methodId: protoInt64(json['chargeTypeId']) ?? 0,
      createdAt: protoUnixTime(json['initTime']),
    );
  }
}

/// A payment waiting to be made, on [url] or by scanning [qrCode].
final class LoxPayment {
  const LoxPayment({
    required this.amount,
    required this.lastChargeId,
    this.url,
    this.qrCode = '',
  });

  final double amount;

  /// The newest charge from before this payment, whose own the backend does not
  /// name.
  final int lastChargeId;
  final Uri? url;
  final String qrCode;

  static LoxPayment? fromResponse(
    Map<String, Object?> body, {
    required double amount,
    required int lastChargeId,
  }) {
    final qrCode = (protoString(body['qrCode']) ?? '').trim();
    // A code that is itself a link also opens on the device showing it.
    final url = _link(protoString(body['paymentUrl'])) ?? _link(qrCode);
    if (url == null && qrCode.isEmpty) return null;
    return LoxPayment(
      amount: amount,
      lastChargeId: lastChargeId,
      url: url,
      qrCode: qrCode,
    );
  }

  static Uri? _link(String? value) {
    final uri = Uri.tryParse((value ?? '').trim());
    if (uri == null || uri.host.isEmpty) return null;
    return uri.isScheme('https') || uri.isScheme('http') ? uri : null;
  }

  LoxCharge? chargeIn(List<LoxCharge> charges) => charges
      .where(
        (charge) =>
            charge.id > lastChargeId && (charge.money - amount).abs() < 0.005,
      )
      .fold(
        null,
        (first, charge) =>
            first == null || charge.id < first.id ? charge : first,
      );

  @override
  String toString() => 'LoxPayment($loxRedacted)';
}

class LoxTopUpActions {
  const LoxTopUpActions(this._ref);

  static const _service = 'PayService';

  final Ref _ref;

  LoxSessionApi get _api => _ref.read(loxSessionApiProvider);

  Future<List<LoxPayMethod>> methods() async {
    final body = await _api.call(_service, 'GetPayMethods');
    return [
      for (final item in protoList(body['methods']))
        ?LoxPayMethod.fromJson(protoMessage(item)),
    ];
  }

  Future<List<LoxCharge>> charges() async {
    final body = await _api.call(_service, 'GetUserChargeOrders');
    return [
      for (final item in protoList(body['orders']))
        ?LoxCharge.fromJson(protoMessage(item)),
    ]..sort((a, b) => b.id.compareTo(a.id));
  }

  /// Opens a payment. Nothing is paid until the user does so with the vendor.
  Future<LoxPayment> start(LoxPayMethod method, double amount) async {
    final before = await charges();
    final payment = LoxPayment.fromResponse(
      await _api.callOnce(_service, 'NewPayment', {
        'vendor': method.vendor,
        'method': method.method,
        'amount': amount,
      }),
      amount: amount,
      lastChargeId: before.firstOrNull?.id ?? 0,
    );
    if (payment == null) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.internal,
        message: '',
      );
    }
    return payment;
  }

  /// Null while the backend does not list the payment. The balance is read
  /// again once it is paid.
  Future<LoxChargeStatus?> check(LoxPayment payment) async {
    final status = payment.chargeIn(await charges())?.status;
    if (status == LoxChargeStatus.paid) {
      await _ref.read(loxAuthRepositoryProvider).loadUser();
    }
    return status;
  }
}

final loxTopUpActionsProvider = Provider<LoxTopUpActions>(LoxTopUpActions.new);

final loxPayMethodsProvider = FutureProvider.autoDispose<List<LoxPayMethod>>(
  (ref) => ref.watch(loxTopUpActionsProvider).methods(),
  retry: (_, _) => null,
);

final loxChargesProvider = FutureProvider.autoDispose<List<LoxCharge>>(
  (ref) => ref.watch(loxTopUpActionsProvider).charges(),
  retry: (_, _) => null,
);
