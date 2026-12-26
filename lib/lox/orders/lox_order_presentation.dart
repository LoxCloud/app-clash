import 'package:fl_clash/common/num.dart';
import 'package:fl_clash/lox/orders/lox_order.dart';
import 'package:fl_clash/models/common.dart';

/// What an order's traffic row reads, and how full its bar is.
///
/// Kept out of the widget so a test can pin the arithmetic without pumping a
/// tree, and so a backend that reports no cap, a partial one, or an exceeded one
/// reads the same way everywhere it is shown.
final class LoxTrafficSummary {
  const LoxTrafficSummary({
    required this.used,
    required this.total,
    required this.progress,
    required this.isCapped,
    required this.isExhausted,
  });

  /// Builds the summary of [order].
  ///
  /// A backend that reports no `transferEnable` leaves [total] null; the row
  /// then shows what was used and no bar, because a bar with no denominator
  /// would be a made-up percentage. A cap of zero or less is the same as no
  /// cap — the backend uses 0 for "unlimited".
  factory LoxTrafficSummary.of(LoxOrder order) {
    final used = (order.upload ?? 0) + (order.download ?? 0);
    final cap = order.total;
    final capped = cap != null && cap > 0;
    if (!capped) {
      return LoxTrafficSummary(
        used: used,
        total: null,
        progress: 0,
        isCapped: false,
        isExhausted: false,
      );
    }
    // Clamped: an order can be reported past its cap, and a bar over 1.0 would
    // overflow the indicator's track.
    final progress = (used / cap).clamp(0.0, 1.0).toDouble();
    return LoxTrafficSummary(
      used: used,
      total: cap,
      progress: progress,
      isCapped: true,
      isExhausted: used >= cap,
    );
  }

  final int used;

  /// The cap, or null when the backend reports none.
  final int? total;

  /// `used / total`, clamped to `[0, 1]`; zero when there is no cap.
  final double progress;

  final bool isCapped;

  /// Whether the used traffic has reached the cap.
  final bool isExhausted;

  /// `1.5 GB / 10 GB`, or just the used figure when nothing caps it.
  String get label {
    final usedText = used.traffic.show;
    final cap = total;
    if (cap == null) return usedText;
    return '$usedText / ${cap.traffic.show}';
  }
}

/// How an order's expiry reads, relative to a clock the caller supplies.
///
/// [now] is a parameter rather than `DateTime.now()` so a test can pin the
/// remaining days instead of depending on the day it runs.
final class LoxExpirySummary {
  const LoxExpirySummary._({
    required this.expireTime,
    required this.daysRemaining,
    required this.kind,
  });

  factory LoxExpirySummary.of(LoxOrder order, {required DateTime now}) {
    final expire = order.expireTime;
    if (expire == null) {
      return const LoxExpirySummary._(
        expireTime: null,
        daysRemaining: null,
        kind: LoxExpiryKind.none,
      );
    }
    // Whole days, counted from the local calendar date rather than from elapsed
    // hours: "1 day left" has to mean "expires tomorrow", not "in 1.4 days".
    final today = DateTime(now.year, now.month, now.day);
    final last = expire.toLocal();
    final lastDay = DateTime(last.year, last.month, last.day);
    final days = lastDay.difference(today).inDays;
    return LoxExpirySummary._(
      expireTime: expire,
      daysRemaining: days,
      kind: days < 0
          ? LoxExpiryKind.expired
          : days == 0
          ? LoxExpiryKind.today
          : LoxExpiryKind.future,
    );
  }

  /// The moment it expires, or null when the order has no expiry.
  final DateTime? expireTime;

  /// Whole calendar days left, negative once it has passed; null with no expiry.
  final int? daysRemaining;

  final LoxExpiryKind kind;

  /// `2027-01-31`, the same shape the page used before.
  String get date {
    final expire = expireTime;
    if (expire == null) return '';
    final local = expire.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  /// `12 days left`, `Expires today`, `Expired 3 days ago`, `No expiry`.
  String get label {
    final days = daysRemaining;
    return switch (kind) {
      LoxExpiryKind.none => 'No expiry',
      LoxExpiryKind.expired => 'Expired ${-days!} ${_days(-days)} ago',
      LoxExpiryKind.today => 'Expires today',
      LoxExpiryKind.future => '$days ${_days(days!)} left',
    };
  }

  static String _days(int count) => count == 1 ? 'day' : 'days';
}

enum LoxExpiryKind {
  /// The backend reported no `expireTime`.
  none,

  /// The expiry date is today.
  today,

  /// At least one whole calendar day is left.
  future,

  /// The expiry date has passed.
  expired,
}
