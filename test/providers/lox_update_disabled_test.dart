import 'dart:async';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records every request that reaches the app's own Dio instances, so a test
/// can assert that the disabled checker sent nothing at all.
final class _RecordingAdapter implements HttpClientAdapter {
  final requests = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    return ResponseBody.fromString('{}', 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _RecordingAdapter adapter;

  setUp(() {
    container = ProviderContainer();
    globalState.container = container;
    adapter = _RecordingAdapter();
    // Both the shared client and the one the upstream update code used: a
    // regression that still reaches GitHub shows up on whichever it picks.
    request.dio.httpClientAdapter = adapter;
    request.releaseDio.httpClientAdapter = adapter;
  });

  tearDown(() {
    container.dispose();
    globalState.isAttach = false;
  });

  group('the shipped update checker', () {
    test('is disabled and answers that the build is current', () async {
      const checker = DisabledLoxUpdateChecker();

      expect(checker.isEnabled, isFalse);
      expect(await checker.check(), isA<LoxUpdateCurrent>());
    });

    test('is the one the app binds', () {
      expect(loxUpdateChecker, isA<DisabledLoxUpdateChecker>());
      expect(loxUpdateChecker.isEnabled, isFalse);
    });
  });

  group('checking for an update', () {
    test('is a no-op that leaves the state idle', () async {
      final action = container.read(updateActionProvider.notifier);

      expect(
        await action.checkUpdate(user: true),
        UpdateCheckOutcome.settled,
      );
      expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
    });

    test('sends no request anywhere', () async {
      final action = container.read(updateActionProvider.notifier);

      await action.checkUpdate();
      await action.checkUpdate(user: true);

      expect(adapter.requests, isEmpty);
    });

    test('never names the upstream repository', () async {
      final action = container.read(updateActionProvider.notifier);

      await action.checkUpdate(user: true);
      await action.testDownload();

      for (final uri in adapter.requests) {
        expect(uri.host, isNot('api.github.com'));
        expect(uri.path, isNot(contains('concord-net/FlClash')));
      }
      expect(adapter.requests, isEmpty);
    });
  });

  group('the download test', () {
    test('is a no-op on a disabled checker', () async {
      final action = container.read(updateActionProvider.notifier);

      await action.testDownload();

      expect(container.read(appUpdateStateProvider), isA<UpdateIdle>());
      expect(adapter.requests, isEmpty);
    });
  });
}
