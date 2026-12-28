import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LoxStatsRange {
  day(1),
  week(7),
  month(30);

  const LoxStatsRange(this.days);

  final int days;
}

typedef LoxStatsPoint = ({DateTime start, int requests});

typedef LoxNodeRequests = ({String name, int requests});

/// Requests, not traffic: the backend declares a traffic history but has none.
final class LoxRequestStats {
  const LoxRequestStats({
    this.total = 0,
    this.points = const [],
    this.nodes = const [],
  });

  final int total;
  final List<LoxStatsPoint> points;
  final List<LoxNodeRequests> nodes;

  static LoxRequestStats fromResponse(Map<String, Object?> body) {
    return LoxRequestStats(
      total: protoInt64(protoMessage(body['summary'])['requestCount']) ?? 0,
      points: [
        for (final item in protoList(body['series']).map(protoMessage))
          if (protoUnixTime(item['bucketStart']) case final start?)
            (start: start, requests: protoInt64(item['requestCount']) ?? 0),
      ],
      nodes: [
        for (final item in protoList(body['topNodes']).map(protoMessage))
          (
            name: switch (protoString(item['nodeName'])) {
              null || '' => protoString(item['nodeId']) ?? '',
              final name => name,
            },
            requests: protoInt64(item['requestCount']) ?? 0,
          ),
      ],
    );
  }
}

/// The IANA name of a fixed offset, whose sign is reversed by convention. An
/// offset that is not whole hours has none.
String loxTimezoneOf(Duration offset) {
  if (offset.inMinutes % 60 != 0 || offset == Duration.zero) return 'UTC';
  return 'Etc/GMT${offset.isNegative ? '+' : '-'}${offset.inHours.abs()}';
}

typedef LoxStatsQuery = ({String orderId, LoxStatsRange range});

final loxRequestStatsProvider = FutureProvider.autoDispose
    .family<LoxRequestStats, LoxStatsQuery>((ref, query) async {
      final now = ref.watch(loxClockProvider)();
      final range = query.range;
      final start = range == LoxStatsRange.day
          ? now.subtract(const Duration(days: 1))
          : DateTime(now.year, now.month, now.day - range.days + 1);
      int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
      return LoxRequestStats.fromResponse(
        await ref
            .watch(loxSessionApiProvider)
            .call('ProxyOrderService', 'GetOrderAccessStats', {
              'orderId': query.orderId,
              'startTime': '${seconds(start)}',
              'endTime': '${seconds(now)}',
              'bucket': range == LoxStatsRange.day
                  ? 'ACCESS_STATS_BUCKET_HOUR'
                  : 'ACCESS_STATS_BUCKET_DAY',
              'timezone': loxTimezoneOf(now.timeZoneOffset),
              'topLimit': 5,
            }),
      );
    }, retry: (_, _) => null);
