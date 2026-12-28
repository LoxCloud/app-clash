import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/lox/lox.dart';

final class LoxOrder {
  const LoxOrder({
    required this.id,
    required this.status,
    this.label = '',
    this.planName = '',
    this.clashUrl = '',
    this.expireTime,
    this.upload,
    this.download,
    this.total,
  });

  final String id;

  final LoxOrderStatus status;

  final String label;

  final String planName;

  /// Carries a `passwd` parameter. Never logged.
  final String clashUrl;

  final DateTime? expireTime;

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

  static LoxOrder? fromSubscription(Map<String, Object?> json) {
    final id = _id(json['orderId']);
    if (id == null) return null;
    return LoxOrder(
      id: id,
      status: _status(json),
      label: (protoString(json['label']) ?? '').trim(),
      planName: (protoString(json['planName']) ?? '').trim(),
      clashUrl: protoString(json['clashUrl']) ?? '',
      expireTime: _seconds(json['expireAt']),
      upload: protoInt64(json['upload']),
      download: protoInt64(json['download']),
      total: protoInt64(json['total']),
    );
  }

  /// `usable` decides, not `status`: an order past its expiry can still read
  /// `active` until the backend's own sweep, and its profile is refused.
  static LoxOrderStatus _status(Map<String, Object?> json) {
    if (protoBool(json['usable']) ?? false) return LoxOrderStatus.active;
    final status = LoxOrderStatus.fromJson(json['status']);
    if (status != LoxOrderStatus.active) return status;
    return json['unusableReason'] == 'order_expired'
        ? LoxOrderStatus.expired
        : LoxOrderStatus.unknown;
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

enum LoxOrderStatus {
  active('active'),
  cancelled('cancelled'),
  expired('expired'),
  failed('failed'),

  /// A status this client does not know, from a newer backend.
  unknown('unspecified');

  const LoxOrderStatus(this.wireName);

  final String wireName;

  static LoxOrderStatus fromJson(Object? value) {
    for (final status in values) {
      if (status.wireName == value) return status;
    }
    return unknown;
  }

  /// The label the account page shows for an inactive order.
  String get label {
    final l10n = currentAppLocalizations;
    return switch (this) {
      active => l10n.loxStatusActive,
      cancelled => l10n.loxStatusCancelled,
      expired => l10n.loxStatusExpired,
      failed => l10n.loxStatusFailed,
      unknown => l10n.loxStatusUnknown,
    };
  }
}
