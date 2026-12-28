import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LoxCheck { service, core, plan, connection }

enum LoxCheckResult { passed, failed, skipped }

typedef LoxCheckEntry = ({LoxCheck check, LoxCheckResult result, String note});

final class LoxDiagnostics {
  const LoxDiagnostics({required this.entries, required this.report});

  final List<LoxCheckEntry> entries;

  /// What support gets, in English whatever the app's language. It names no
  /// account, address, node or subscription, only the order.
  final String report;
}

class LoxProbes {
  const LoxProbes(this._ref);

  final Ref _ref;

  Future<int> service() => _timed(
    () => _ref
        .read(loxApiClientProvider)
        .unary('api.v1.StatusService', 'HealthCheck', allowRefresh: false),
  );

  Future<int>? connection() {
    final client = createProxyHttpClient(loxRunningProxy(_ref));
    if (client == null) return null;
    return _timed(() async {
      try {
        final request = await client
            .getUrl(Uri.parse(defaultTestUrl))
            .timeout(const Duration(seconds: 10));
        final response = await request.close().timeout(
          const Duration(seconds: 10),
        );
        if (response.statusCode >= HttpStatus.badRequest) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        return null;
      } finally {
        client.close(force: true);
      }
    });
  }

  Future<int> _timed(Future<Object?> Function() run) async {
    final watch = Stopwatch()..start();
    await run();
    return watch.elapsedMilliseconds;
  }
}

final loxProbesProvider = Provider<LoxProbes>(LoxProbes.new);

final loxDiagnosticsProvider = FutureProvider.autoDispose<LoxDiagnostics>((
  ref,
) async {
  final probes = ref.watch(loxProbesProvider);
  final core = ref.read(coreStatusProvider);
  final phase = ref.read(loxPlanStatusProvider)?.phase;
  final profileId = ref.read(currentProfileIdProvider);
  final order = ref
      .read(loxOrderStateProvider)
      .managed
      .where((entry) => entry.profileId == profileId)
      .firstOrNull;
  final running = ref.read(isStartProvider);
  final paused = ref.read(servicePausedProvider);
  final tun = ref.read(
    patchClashConfigProvider.select((config) => config.tun.enable),
  );
  final (service, connection) = await (
    _probe(LoxCheck.service, probes.service()),
    _probe(LoxCheck.connection, probes.connection()),
  ).wait;
  final entries = <LoxCheckEntry>[
    service,
    (
      check: LoxCheck.core,
      result: core == CoreStatus.connected
          ? LoxCheckResult.passed
          : LoxCheckResult.failed,
      note: core.name,
    ),
    (
      check: LoxCheck.plan,
      result: switch (phase) {
        LoxPlanPhase.active => LoxCheckResult.passed,
        null || LoxPlanPhase.unselected => LoxCheckResult.skipped,
        _ => LoxCheckResult.failed,
      },
      note: phase?.name ?? 'own profile',
    ),
    connection,
  ];
  return LoxDiagnostics(
    entries: entries,
    report: [
      'App: ${globalState.packageInfo.version}',
      'System: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      if (order != null) 'Order: #${order.orderId}',
      'Running: ${running ? (paused ? 'paused' : 'yes') : 'no'}',
      'TUN: ${tun ? 'on' : 'off'}',
      for (final (:check, :result, :note) in entries)
        '${check.name}: ${result.name} ($note)',
    ].join('\n'),
  );
}, retry: (_, _) => null);

Future<LoxCheckEntry> _probe(LoxCheck check, Future<int>? run) async {
  if (run == null) {
    return (
      check: check,
      result: LoxCheckResult.skipped,
      note: 'not connected',
    );
  }
  try {
    return (
      check: check,
      result: LoxCheckResult.passed,
      note: '${await run} ms',
    );
  } on Exception catch (error) {
    // An exception's own text can name an address.
    final reason = switch (error) {
      LoxRpcException(:final connectCode) => connectCode,
      _ => '${error.runtimeType}',
    };
    return (check: check, result: LoxCheckResult.failed, note: reason);
  }
}
