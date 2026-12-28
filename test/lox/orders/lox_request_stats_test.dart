import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_lox_api.dart';

void main() {
  test('reads counts the backend writes as strings', () {
    final stats = LoxRequestStats.fromResponse({
      'summary': {'requestCount': '42'},
      'series': [
        {'bucketStart': '86400', 'requestCount': '40'},
        {'bucketStart': '172800'},
      ],
      'topNodes': [
        {'nodeId': 'hk1', 'nodeName': 'Hong Kong 1', 'requestCount': '30'},
        {'nodeId': 'jp1', 'requestCount': '12'},
      ],
    });

    expect(stats.total, 42);
    expect(stats.points.map((point) => point.requests), [40, 0]);
    expect(stats.nodes.map((node) => node.name), ['Hong Kong 1', 'jp1']);
  });

  test('names a whole-hour offset the way IANA does', () {
    expect(loxTimezoneOf(const Duration(hours: 8)), 'Etc/GMT-8');
    expect(loxTimezoneOf(const Duration(hours: -5)), 'Etc/GMT+5');
    expect(loxTimezoneOf(Duration.zero), 'UTC');
    expect(loxTimezoneOf(const Duration(hours: 5, minutes: 30)), 'UTC');
  });

  test('a month stays inside the window the backend accepts', () async {
    final api = FakeLoxApi();
    final now = DateTime(2026, 3, 1, 23, 59);
    final container = ProviderContainer(
      overrides: [
        loxSessionApiProvider.overrideWithValue(api),
        loxClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);

    for (final range in LoxStatsRange.values) {
      final provider = loxRequestStatsProvider((orderId: '7', range: range));
      container.listen(provider, (_, _) {});
      await container.read(provider.future);
      final body = api.calls.last.body;
      final seconds =
          int.parse('${body['endTime']}') - int.parse('${body['startTime']}');

      expect(seconds, lessThanOrEqualTo(31 * Duration.secondsPerDay));
      expect(seconds, greaterThan((range.days - 1) * Duration.secondsPerDay));
    }
  });
}
