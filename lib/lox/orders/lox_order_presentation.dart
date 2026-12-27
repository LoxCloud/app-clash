import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/num.dart';
import 'package:fl_clash/lox/orders/lox_order.dart';
import 'package:fl_clash/models/common.dart';

final class LoxTrafficSummary {
  const LoxTrafficSummary({
    required this.used,
    required this.total,
    required this.progress,
    required this.isCapped,
    required this.isExhausted,
  });

  factory LoxTrafficSummary.of(LoxOrder order) {
    final used = (order.upload ?? 0) + (order.download ?? 0);
    final cap = order.total;
    // The backend reports 0 for "unlimited".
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
    return LoxTrafficSummary(
      used: used,
      total: cap,
      progress: (used / cap).clamp(0.0, 1.0).toDouble(),
      isCapped: true,
      isExhausted: used >= cap,
    );
  }

  final int used;
  final int? total;
  final double progress;
  final bool isCapped;
  final bool isExhausted;

  String get label {
    final usedText = used.traffic.show;
    final cap = total;
    if (cap == null) return usedText;
    return '$usedText / ${cap.traffic.show}';
  }
}

final class LoxExpirySummary {
  const LoxExpirySummary._({required this.daysRemaining, required this.kind});

  factory LoxExpirySummary.of(LoxOrder order, {required DateTime now}) {
    final expire = order.expireTime?.toLocal();
    if (expire == null) {
      return const LoxExpirySummary._(
        daysRemaining: null,
        kind: LoxExpiryKind.none,
      );
    }
    // Local calendar dates, subtracted in UTC: a local day can last 23 hours.
    final days = DateTime.utc(
      expire.year,
      expire.month,
      expire.day,
    ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    return LoxExpirySummary._(
      daysRemaining: days,
      kind: days < 0
          ? LoxExpiryKind.expired
          : days == 0
          ? LoxExpiryKind.today
          : LoxExpiryKind.future,
    );
  }

  /// Negative once the expiry date has passed; null with no expiry.
  final int? daysRemaining;

  final LoxExpiryKind kind;

  String get label {
    final l10n = currentAppLocalizations;
    return switch (kind) {
      LoxExpiryKind.none => l10n.loxNoExpiry,
      LoxExpiryKind.expired => l10n.loxExpiredDaysAgo(-daysRemaining!),
      LoxExpiryKind.today => l10n.loxExpiresToday,
      LoxExpiryKind.future => l10n.loxDaysLeft(daysRemaining!),
    };
  }
}

enum LoxExpiryKind { none, today, future, expired }
