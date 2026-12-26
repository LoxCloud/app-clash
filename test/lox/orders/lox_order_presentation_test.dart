import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

LoxOrder _order({
  String id = '1',
  LoxOrderStatus status = LoxOrderStatus.active,
  int? upload,
  int? download,
  int? total,
  DateTime? expireTime,
}) {
  return LoxOrder(
    id: id,
    status: status,
    upload: upload,
    download: download,
    total: total,
    expireTime: expireTime,
  );
}

void main() {
  group('a plan traffic summary', () {
    test('reads used against the cap and fills the bar to the same ratio', () {
      // 1 GiB used of 10 GiB.
      final summary = LoxTrafficSummary.of(
        _order(
          upload: 512 * 1024 * 1024,
          download: 512 * 1024 * 1024,
          total: 10 * 1024 * 1024 * 1024,
        ),
      );

      expect(summary.used, 1024 * 1024 * 1024);
      expect(summary.total, 10 * 1024 * 1024 * 1024);
      expect(summary.isCapped, isTrue);
      expect(summary.isExhausted, isFalse);
      expect(summary.progress, closeTo(0.1, 1e-9));
      expect(summary.label, '1GB / 10GB');
    });

    test('adds upload and download into one used figure', () {
      final summary = LoxTrafficSummary.of(
        _order(upload: 300, download: 700, total: 10000),
      );

      expect(summary.used, 1000);
      expect(summary.progress, closeTo(0.1, 1e-9));
    });

    test('reports no cap when the backend reports none', () {
      final summary = LoxTrafficSummary.of(_order(upload: 5, download: 5));

      expect(summary.total, isNull);
      expect(summary.isCapped, isFalse);
      expect(summary.isExhausted, isFalse);
      expect(
        summary.progress,
        0,
        reason: 'a bar with no denominator would be a made-up percentage',
      );
      expect(summary.label, '10B');
    });

    test('treats a zero or negative cap as unlimited', () {
      // The backend uses 0 for "unlimited", so it must not read as exhausted.
      for (final total in [0, -1]) {
        final summary = LoxTrafficSummary.of(
          _order(upload: 100, download: 100, total: total),
        );

        expect(summary.isCapped, isFalse, reason: '$total');
        expect(summary.isExhausted, isFalse, reason: '$total');
      }
    });

    test('marks an order that reached its cap as exhausted', () {
      final summary = LoxTrafficSummary.of(
        _order(upload: 500, download: 500, total: 1000),
      );

      expect(summary.isExhausted, isTrue);
      expect(summary.progress, 1.0);
    });

    test('clamps a bar reported past the cap instead of overflowing it', () {
      final summary = LoxTrafficSummary.of(
        _order(upload: 900, download: 900, total: 1000),
      );

      expect(summary.used, 1800);
      expect(summary.progress, 1.0);
      expect(summary.isExhausted, isTrue);
    });

    test('treats absent traffic fields as nothing used', () {
      final summary = LoxTrafficSummary.of(_order(total: 1000));

      expect(summary.used, 0);
      expect(summary.progress, 0);
      expect(summary.isExhausted, isFalse);
    });
  });

  group('a plan expiry summary', () {
    // A fixed clock: the point of the injected time is that these numbers never
    // depend on the day the suite runs.
    final now = DateTime(2026, 12, 26, 14, 30);

    test('counts whole calendar days left', () {
      final summary = LoxExpirySummary.of(
        _order(expireTime: DateTime(2027, 1, 7)),
        now: now,
      );

      expect(summary.kind, LoxExpiryKind.future);
      expect(summary.daysRemaining, 12);
      expect(summary.label, '12 days left');
      expect(summary.date, '2027-01-07');
    });

    test('says one day, not one days', () {
      final summary = LoxExpirySummary.of(
        _order(expireTime: DateTime(2026, 12, 27)),
        now: now,
      );

      expect(summary.daysRemaining, 1);
      expect(summary.label, '1 day left');
    });

    test('says today for an expiry later on the same day', () {
      // Same date, hours in the future: still "today", not "1 day left".
      final summary = LoxExpirySummary.of(
        _order(expireTime: DateTime(2026, 12, 26, 23, 59)),
        now: now,
      );

      expect(summary.kind, LoxExpiryKind.today);
      expect(summary.daysRemaining, 0);
      expect(summary.label, 'Expires today');
    });

    test('counts a past date as days ago', () {
      final summary = LoxExpirySummary.of(
        _order(expireTime: DateTime(2026, 12, 23)),
        now: now,
      );

      expect(summary.kind, LoxExpiryKind.expired);
      expect(summary.daysRemaining, -3);
      expect(summary.label, 'Expired 3 days ago');
    });

    test('says one day ago for a single day', () {
      final summary = LoxExpirySummary.of(
        _order(expireTime: DateTime(2026, 12, 25)),
        now: now,
      );

      expect(summary.label, 'Expired 1 day ago');
    });

    test('reports no expiry when the backend sends none', () {
      final summary = LoxExpirySummary.of(_order(), now: now);

      expect(summary.kind, LoxExpiryKind.none);
      expect(summary.daysRemaining, isNull);
      expect(summary.expireTime, isNull);
      expect(summary.label, 'No expiry');
      expect(summary.date, '');
    });

    test('reads an expiry in UTC against the local calendar', () {
      // The backend sends UTC seconds; a person reads their own date. Midnight
      // UTC on the 7th is the 7th or the 8th depending on the offset, and both
      // are the local date of that instant, never the UTC one.
      final expire = DateTime.utc(2027, 1, 7);
      final summary = LoxExpirySummary.of(_order(expireTime: expire), now: now);

      expect(summary.expireTime, expire);
      final local = expire.toLocal();
      expect(
        summary.date,
        '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}',
      );
    });
  });
}
