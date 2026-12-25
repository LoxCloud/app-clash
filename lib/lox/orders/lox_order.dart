import 'package:fl_clash/lox/lox.dart';

/// A `ProxyOrder` as `api.v1.ProxyOrderService` returns it.
///
/// The list endpoint omits both the subscription URLs and the plan name, so an
/// order built from a list has neither; [LoxOrderSync] fetches the URLs per order
/// and the plan names once.
final class LoxOrder {
  const LoxOrder({
    required this.id,
    required this.status,
    this.planId,
    this.initTime,
    this.expireTime,
    this.comment = '',
    this.upload,
    this.download,
    this.total,
  });

  /// The order id, which is what a subscription URL is keyed by.
  final String id;

  final LoxOrderStatus status;

  /// The plan this order is for, used to look up its name.
  final int? planId;

  final DateTime? initTime;
  final DateTime? expireTime;

  /// The buyer's own note for the order, which takes priority as a label.
  final String comment;

  /// Traffic totals from `proxyUser`, when the backend reports them.
  final int? upload;
  final int? download;
  final int? total;

  /// Whether this order should become a managed profile.
  bool get isActive => status == LoxOrderStatus.active;

  /// Whether the order is over, either by expiring or by being cancelled.
  bool get isInactive => !isActive;

  /// Whether the order has run out of traffic, when the backend reports a cap.
  bool get isOutOfTraffic {
    final cap = total;
    if (cap == null || cap <= 0) return false;
    return (upload ?? 0) + (download ?? 0) >= cap;
  }

  static LoxOrder? fromJson(Map<String, Object?> json) {
    final id = _id(json['id']);
    if (id == null) return null;
    final proxyUser = protoMessage(json['proxyUser']);
    return LoxOrder(
      id: id,
      status: LoxOrderStatus.fromJson(json['status']),
      planId: protoInt64(json['planId']),
      initTime: _seconds(json['initTime']),
      expireTime: _seconds(json['expireTime']),
      comment: (protoString(json['comment']) ?? '').trim(),
      upload: protoInt64(proxyUser['u']),
      download: protoInt64(proxyUser['d']),
      total: protoInt64(proxyUser['transferEnable']),
    );
  }

  /// `id` is an `int64`, which Proto3 JSON writes as a string.
  static String? _id(Object? value) {
    return switch (value) {
      final String text when text.isNotEmpty => text,
      final int number => '$number',
      _ => null,
    };
  }

  static DateTime? _seconds(Object? value) {
    final seconds = protoInt64(value);
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  @override
  String toString() => 'LoxOrder($id, ${status.wireName})';
}

/// `ProxyOrder.status`, which the backend may send as a number or as the enum
/// name.
enum LoxOrderStatus {
  /// `ORDER_STATUS_ACTIVE` / 1 — the only status that becomes a profile.
  active('ORDER_STATUS_ACTIVE', 1),

  cancelled('ORDER_STATUS_CANCELLED', 2),
  expired('ORDER_STATUS_EXPIRED', 3),
  failed('ORDER_STATUS_FAILED', 4),

  /// A status this client does not know, from a newer backend.
  unknown('ORDER_STATUS_UNKNOWN', 0);

  const LoxOrderStatus(this.wireName, this.code);

  final String wireName;
  final int code;

  static LoxOrderStatus fromJson(Object? value) {
    final code = protoInt64(value);
    if (code != null) {
      for (final status in values) {
        if (status.code == code) return status;
      }
    }
    final name = protoString(value);
    if (name != null) {
      for (final status in values) {
        if (status.wireName == name) return status;
      }
    }
    return unknown;
  }

  /// The label the account page shows for an inactive order.
  String get label => switch (this) {
    active => 'Active',
    cancelled => 'Cancelled',
    expired => 'Expired',
    failed => 'Failed',
    unknown => 'Unknown',
  };
}

/// The `stat` block of `GetProxyOrderList`.
final class LoxOrderStats {
  const LoxOrderStats({this.total = 0, this.active = 0, this.expired = 0});

  final int total;
  final int active;
  final int expired;

  static LoxOrderStats fromJson(Map<String, Object?> json) {
    return LoxOrderStats(
      total: protoInt64(json['total']) ?? 0,
      active: protoInt64(json['active']) ?? 0,
      expired: protoInt64(json['expired']) ?? 0,
    );
  }
}

/// What `GetProxyOrderList` returned.
final class LoxOrderList {
  const LoxOrderList({required this.orders, required this.stats});

  final List<LoxOrder> orders;
  final LoxOrderStats stats;

  Iterable<LoxOrder> get activeOrders =>
      orders.where((order) => order.isActive);

  Iterable<LoxOrder> get inactiveOrders =>
      orders.where((order) => order.isInactive);

  static LoxOrderList fromResponse(Map<String, Object?> body) {
    return LoxOrderList(
      orders: [
        for (final item in protoList(body['orders']))
          ?LoxOrder.fromJson(protoMessage(item)),
      ],
      stats: LoxOrderStats.fromJson(protoMessage(body['stat'])),
    );
  }
}
