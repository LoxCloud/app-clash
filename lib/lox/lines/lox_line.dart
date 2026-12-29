import 'package:fl_clash/lox/lox.dart';

final class LoxLine {
  const LoxLine({this.region = '', this.rate = 1, this.isRelay = false});

  final String region;

  /// How much of the plan's traffic a byte counts for.
  final double rate;
  final bool isRelay;

  String get rateLabel =>
      '${rate == rate.truncateToDouble() ? rate.toInt() : rate}x';

  static Map<String, LoxLine> fromNodeMeta(Object? value) => {
    for (final item in protoList(value).map(protoMessage))
      if (protoString(item['proxyName']) case final name? when name.isNotEmpty)
        name: LoxLine(
          region: _regionOf(item['regionCode']),
          rate: _rateOf(item['trafficRate']),
          isRelay: protoBool(item['isRelay']) ?? false,
        ),
  };

  static String _regionOf(Object? value) =>
      (protoString(value) ?? '').trim().toUpperCase();

  /// Proto3 JSON leaves a zero out, and a line that costs nothing is a rate.
  static double _rateOf(Object? value) => switch (value) {
    final num rate when rate >= 0 && rate.isFinite => rate.toDouble(),
    _ => 0,
  };

  List<Object?> toJson() => [region, rate, isRelay];

  static LoxLine? fromJson(Object? value) => switch (value) {
    [final String region, final num rate, final bool isRelay] => LoxLine(
      region: region,
      rate: rate.toDouble(),
      isRelay: isRelay,
    ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is LoxLine &&
      other.region == region &&
      other.rate == rate &&
      other.isRelay == isRelay;

  @override
  int get hashCode => Object.hash(region, rate, isRelay);
}
