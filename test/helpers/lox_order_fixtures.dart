import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_lox_writer.dart';
import 'lox_test_server.dart';

/// 1 GiB up, 2 GiB down, 10 GiB total, expiring at 2099-01-01.
const loxTestTraffic =
    '"upload":"1073741824","download":"2147483648","total":"10737418240",'
    '"expireAt":"4070908800"';

const loxTestProfile = 'proxies: []\n';

String loxTestOrder({
  required String id,
  String status = 'active',
  bool? usable,
  String unusableReason = '',
  String? label,
  String? clashUrl,
}) {
  final url = clashUrl ?? 'https://sub.test/api/v1/sub/clash/$id?passwd=pw$id';
  return '{"orderId":"$id","label":"${label ?? 'Standard-$id'}",'
      '"planName":"Standard","status":"$status",'
      '"usable":${usable ?? status == 'active'},'
      '"unusableReason":"$unusableReason","clashUrl":"$url",$loxTestTraffic}';
}

/// Answers as the backend does; [failing] orders get `not_found`.
void serveLoxOrders({
  required LoxTestServer server,
  required List<String> orders,
  String? requireBearer,
  String profile = loxTestProfile,
  String traffic = loxTestTraffic,
  int unreadMessages = 0,
  List<String> announcements = const [],
  Set<String> failing = const {},
}) {
  // The first matching handler wins, so a re-serve must not stack on the last.
  server.reset();
  // Both calls are user-scoped, so one without a bearer token comes back 401 in
  // production. Requiring it here catches a call site that forgot to pass one.
  if (requireBearer != null) server.requireBearer(requireBearer);
  server.on((uri) => uri.path.endsWith('/GetClientBootstrap'), (request, _) {
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      '{"subscriptions":[${orders.join(',')}],'
      '"unreadMessages":"$unreadMessages",'
      '"announcements":[${announcements.join(',')}]}',
    );
  });
  server.on((uri) => uri.path.endsWith('/FetchClashProfile'), (
    request,
    captured,
  ) {
    request.response.headers.contentType = ContentType.json;
    if (failing.contains(captured.json['orderId'])) {
      request.response.statusCode = 404;
      request.response.write('{"code":"not_found","message":"no such order"}');
      return;
    }
    final etag = loxProfileEtag(utf8.encode(profile));
    final current = captured.json['ifNoneMatch'] == etag;
    request.response.write(
      jsonEncode({
        if (current) 'notModified': true,
        'etag': etag,
        if (!current) 'profileYaml': profile,
        'nodeMeta': [
          {'proxyName': 'HK 1', 'regionCode': 'HK', 'trafficRate': 1},
        ],
        'subscriptionInfo': jsonDecode('{$traffic}'),
      }),
    );
  });
}

/// A sync over [server], with a recording writer.
LoxOrderSync loxTestSync(
  LoxTestServer server, {
  required FakeLoxProfileWriter writer,
  LoxManagedProfileStore? store,
}) {
  return LoxOrderSync(
    client: LoxApiClient(baseUrl: server.baseUrl),
    writer: writer,
    store: store ?? LoxManagedProfileStore(),
  );
}

/// Starts a server and gives the app a working preferences store.
Future<LoxTestServer> startLoxTestServer() async {
  final server = await LoxTestServer.start();
  addTearDown(server.close);
  return server;
}
