import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/common_button.dart';

import 'host_scaffold.dart';
import 'test_app.dart';

/// Serves a fixed asset body for the release download, and the checksum file
/// the flow asks for first.
class ReleaseAdapter implements HttpClientAdapter {
  ReleaseAdapter({required this.sums, required this.asset});

  final String sums;
  final ResponseBody Function() asset;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.endsWith('/${updateChecksumsName('v0.8.96')}')) {
      return ResponseBody.fromString(sums, 200);
    }
    return asset();
  }

  @override
  void close({bool force = false}) {}
}

/// Answers the release check with [release], after [gate] when one is set.
class FeedAdapter implements HttpClientAdapter {
  FeedAdapter(this.release, {this.gate});

  final Map<String, dynamic> release;
  final Future<void>? gate;
  var requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    await gate;
    return ResponseBody.fromString(
      jsonEncode(release),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Fails every request, standing in for an unreachable release host.
class FailingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw DioException.connectionError(
    requestOptions: options,
    reason: 'offline',
  );

  @override
  void close({bool force = false}) {}
}

/// Answers the release check with a release of this [body]; [tag] defaults to
/// one newer than the running build.
FeedAdapter serveRelease(
  String? body, {
  String? tag = 'v0.8.96',
  Future<void>? gate,
}) {
  final previous = request.dio.httpClientAdapter;
  final adapter = FeedAdapter({'tag_name': ?tag, 'body': body}, gate: gate);
  request.dio.httpClientAdapter = adapter;
  addTearDown(() => request.dio.httpClientAdapter = previous);
  return adapter;
}

Future<UpdateCheckOutcome> checkUpdate(
  ProviderContainer container, {
  bool user = false,
}) => container.read(updateActionProvider.notifier).checkUpdate(user: user);

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  Locale? locale,
  bool remote = false,
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  // appSettingProvider is autoDispose; in the app `configProvider` keeps it
  // alive, so the test has to hold a listener or edits are dropped.
  container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
  container
      .read(viewSizeProvider.notifier)
      .update((_) => const Size(1200, 800));

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        remoteFocus: remote,
        child: const HostScaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

String? focusedButtonLabel() {
  final button = FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<TextButton>();
  if (button == null) return null;
  final label = find.descendant(
    of: find.byWidget(button),
    matching: find.byType(Text),
  );
  return (label.evaluate().single.widget as Text).data;
}

/// The dialog blocks until the user answers, so tests must close it before
/// awaiting the call that opened it.
Future<void> tapCancel(WidgetTester tester) async {
  await tester.tap(find.byType(TextButton).first);
  await tester.pumpAndSettle();
}
