import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

class LoxRequestStatsView extends ConsumerStatefulWidget {
  const LoxRequestStatsView({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<LoxRequestStatsView> createState() =>
      _LoxRequestStatsViewState();
}

class _LoxRequestStatsViewState extends ConsumerState<LoxRequestStatsView> {
  var _range = LoxStatsRange.week;

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final query = (orderId: widget.orderId, range: _range);
    final state = ref.watch(loxRequestStatsProvider(query));
    final stats = state.value;
    return Scaffold(
      title: l10n.loxRequestTrend,
      body: SectionsView(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: SegmentedControl<LoxStatsRange>(
              segments: [
                (LoxStatsRange.day, l10n.loxLastDay),
                (LoxStatsRange.week, l10n.loxLastDays(LoxStatsRange.week.days)),
                (
                  LoxStatsRange.month,
                  l10n.loxLastDays(LoxStatsRange.month.days),
                ),
              ],
              value: _range,
              onChanged: (range) => setState(() => _range = range),
            ),
          ),
          generateSection(
            items: [
              if (state.error case final LoxRpcException error)
                LoxErrorRow(
                  message: loxErrorText(error),
                  onRetry: () => ref.invalidate(loxRequestStatsProvider(query)),
                )
              else if (stats == null)
                ListItem(
                  title: Text(l10n.loading),
                  trailing: const ActivityIndicator(size: 24),
                )
              else
                ListItem(
                  title: Text(l10n.loxRequestCount(stats.total)),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _Bars(range: _range, points: stats.points),
                  ),
                ),
            ],
            footer: l10n.loxRequestTrendTip,
          ),
          if (stats != null)
            generateSection(
              title: l10n.loxTopNodes,
              items: [
                for (final (:name, :requests) in stats.nodes)
                  ListItem(
                    title: Text(name),
                    subtitle: Text(l10n.loxRequestCount(requests)),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.range, required this.points});

  final LoxStatsRange range;
  final List<LoxStatsPoint> points;

  static const _height = 120.0;

  String _label(DateTime time) => range == LoxStatsRange.day
      ? time.showTime.substring(0, 5)
      : time.show.substring(5);

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) return const SizedBox.shrink();
    final peak = points.fold(
      1,
      (peak, point) => math.max(peak, point.requests),
    );
    final color = context.colorScheme.primary;
    return ExcludeSemantics(
      child: Column(
        spacing: 4,
        children: [
          SizedBox(
            height: _height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: points.length > 10 ? 2 : 8,
              children: [
                for (final point in points)
                  Expanded(
                    child: Container(
                      height: math.max(2, _height * point.requests / peak),
                      decoration: ShapeDecoration(
                        color: point.requests == 0 ? color.opacity15 : color,
                        shape: AppShape.all(AppCorner.xs),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_label(points.first.start)),
              Text(_label(points.last.start)),
            ],
          ),
        ],
      ),
    );
  }
}
