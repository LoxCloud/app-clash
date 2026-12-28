import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../helpers/signed_out_lox.dart';

final class _Probes implements LoxProbes {
  const _Probes({required this.onService, this.onConnection});

  final Future<int> Function() onService;
  final Future<int> Function()? onConnection;

  @override
  Future<int> service() => onService();

  @override
  Future<int>? connection() => onConnection?.call();
}

void main() {
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'app',
      packageName: 'app',
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  Future<LoxDiagnostics> run(LoxProbes probes) {
    final container = ProviderContainer(
      overrides: [
        ...quietLoxClient,
        loxTokenStoreProvider.overrideWithValue(InMemoryLoxTokenStore()),
        loxProbesProvider.overrideWithValue(probes),
        loxPlanStatusProvider.overrideWithValue(
          const LoxPlanStatus(LoxPlanPhase.active, label: 'secret plan'),
        ),
        isStartProvider.overrideWithValue(false),
        currentProfileIdProvider.overrideWithValue(5),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(loxOrderStateProvider.notifier)
        .seedForTest(
          const LoxOrderState(
            managed: [
              LoxManagedProfile(orderId: '7', profileId: 5, label: 'secret'),
            ],
          ),
        );
    container.listen(loxDiagnosticsProvider, (_, _) {});
    return container.read(loxDiagnosticsProvider.future);
  }

  LoxCheckResult resultOf(LoxDiagnostics diagnostics, LoxCheck check) =>
      diagnostics.entries.singleWhere((entry) => entry.check == check).result;

  test('reports what works and what is not in use', () async {
    final diagnostics = await run(_Probes(onService: () async => 80));

    expect(resultOf(diagnostics, LoxCheck.service), LoxCheckResult.passed);
    expect(resultOf(diagnostics, LoxCheck.plan), LoxCheckResult.passed);
    expect(resultOf(diagnostics, LoxCheck.connection), LoxCheckResult.skipped);
    expect(diagnostics.report, contains('service: passed (80 ms)'));
    expect(diagnostics.report, contains('Order: #7'));
  });

  test('a failure keeps addresses and names out of the report', () async {
    final diagnostics = await run(
      _Probes(
        onService: () async => throw const LoxRpcException(
          connectCode: LoxConnectCode.unavailable,
          message: 'could not reach api.example.test?token=abc',
          isTransportFailure: true,
        ),
        onConnection: () async => throw const SocketException(
          'refused',
          osError: OSError('node.example.test'),
        ),
      ),
    );

    expect(resultOf(diagnostics, LoxCheck.service), LoxCheckResult.failed);
    expect(resultOf(diagnostics, LoxCheck.connection), LoxCheckResult.failed);
    expect(diagnostics.report, isNot(contains('example.test')));
    expect(diagnostics.report, isNot(contains('secret')));
    expect(diagnostics.report, contains('service: failed (unavailable)'));
  });
}
