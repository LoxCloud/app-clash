import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const loxPlanPeriods = [1, 3, 6, 12];

/// A renewal is refused once an order has been over for longer.
const loxRenewalGrace = Duration(days: 30);

String loxMoney(num amount) => '¥${amount.toStringAsFixed(2)}';

final class LoxPlanOffer {
  const LoxPlanOffer({
    required this.id,
    this.name = '',
    this.info = '',
    this.trafficGb = 0,
    this.prices = const {},
  });

  final int id;
  final String name;
  final String info;

  final int trafficGb;

  /// By months, without unpriced ones, for which the backend charges nothing.
  final Map<int, double> prices;

  static LoxPlanOffer? fromJson(Map<String, Object?> json) {
    final id = protoInt64(json['id']);
    if (id == null) return null;
    const fields = [
      'monthPrice',
      'threeMonthPrice',
      'halfYearPrice',
      'yearPrice',
    ];
    return LoxPlanOffer(
      id: id,
      name: (protoString(json['name']) ?? '').trim(),
      info: (protoString(json['info']) ?? '').trim(),
      trafficGb: protoInt64(json['traffic']) ?? 0,
      prices: {
        for (final (index, field) in fields.indexed)
          if (json[field] case final num price when price > 0)
            loxPlanPeriods[index]: price.toDouble(),
      },
    );
  }
}

final loxPlanOffersProvider = FutureProvider.autoDispose<List<LoxPlanOffer>>((
  ref,
) async {
  final body = await ref
      .watch(loxSessionApiProvider)
      .call('ProxyOrderService', 'GetPlanList');
  return [
    for (final item in protoList(body['plans']).map(protoMessage))
      if ((protoInt64(item['stock']) ?? 0) > 0)
        if (LoxPlanOffer.fromJson(item) case final offer?
            when offer.prices.isNotEmpty)
          offer,
  ];
}, retry: (_, _) => null);

typedef LoxRenewalQuote = ({double price, int earlyDays});

final loxRenewalQuotesProvider = FutureProvider.autoDispose
    .family<Map<int, LoxRenewalQuote>, String>((ref, orderId) async {
      final api = ref.watch(loxSessionApiProvider);
      final bodies = await Future.wait([
        for (final months in loxPlanPeriods)
          api.call('ProxyOrderService', 'GetEarlyRenewalInfo', {
            'orderId': orderId,
            'month': months,
          }),
      ]);
      return {
        for (final (index, body) in bodies.indexed)
          if (body['price'] case final num price when price > 0)
            loxPlanPeriods[index]: (
              price: price.toDouble(),
              earlyDays:
                  (protoInt64(body['extendedTime']) ?? 0) ~/
                  Duration.secondsPerDay,
            ),
      };
    }, retry: (_, _) => null);

typedef LoxUpgradeOptions = ({List<LoxPlanOffer> plans, String reason});

final loxUpgradeOptionsProvider = FutureProvider.autoDispose
    .family<LoxUpgradeOptions, String>((ref, orderId) async {
      final body = await ref.watch(loxSessionApiProvider).call(
        'ProxyOrderService',
        'GetProxyOrderUpgradeOptions',
        {'orderId': orderId},
      );
      return (
        plans: [
          for (final item in protoList(body['plans']))
            ?LoxPlanOffer.fromJson(protoMessage(item)),
        ],
        reason: protoString(body['unavailableReason']) ?? '',
      );
    }, retry: (_, _) => null);

final class LoxUpgradePreview {
  const LoxUpgradePreview({
    required this.token,
    required this.target,
    this.oldExpiry,
    this.newExpiry,
    this.validUntil,
  });

  final String token;
  final LoxPlanOffer target;
  final DateTime? oldExpiry;
  final DateTime? newExpiry;
  final DateTime? validUntil;

  static LoxUpgradePreview? fromResponse(Map<String, Object?> body) {
    final token = protoString(body['token']) ?? '';
    final target = LoxPlanOffer.fromJson(protoMessage(body['targetPlan']));
    if (token.isEmpty || target == null) return null;
    return LoxUpgradePreview(
      token: token,
      target: target,
      oldExpiry: protoUnixTime(body['oldExpireTime']),
      newExpiry: protoUnixTime(body['estimatedExpireTime']),
      validUntil: protoUnixTime(body['validUntil']),
    );
  }
}

bool canRenewLoxOrder(LoxOrder order, {required DateTime now}) {
  if (order.isActive) return true;
  final expiry = order.expireTime;
  return order.status == LoxOrderStatus.expired &&
      expiry != null &&
      now.difference(expiry) < loxRenewalGrace;
}
