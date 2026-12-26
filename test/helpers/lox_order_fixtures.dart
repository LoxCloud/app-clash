import 'dart:io';

import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_lox_writer.dart';
import 'lox_test_server.dart';

/// A `Subscription-Userinfo` header value: 1 GiB up, 2 GiB down, 10 GiB total,
/// expiring at 2099-01-01.
const loxTestUserinfo =
    'upload=1073741824; download=2147483648; total=10737418240; '
    'expire=4070908800';

/// A `ProxyOrder` JSON body, with every field the sync reads.
String loxTestOrder({
  required String id,
  int status = 1,
  int planId = 3,
  String comment = '',
  int expireTime = 4070908800,
}) {
  return '{"id":"$id","planId":$planId,"status":$status,'
      '"initTime":"1765000000","expireTime":"$expireTime",'
      '"comment":"$comment",'
      '"proxyUser":{"u":"1073741824","d":"2147483648",'
      '"transferEnable":"10737418240"}}';
}

/// Serves the three RPCs plus the subscription endpoint a sync needs.
///
/// Subscription URLs point back at the same test server, so the fetch resolves
/// without DNS.
void serveLoxOrders({
  required LoxTestServer server,
  required List<String> orders,
  String? requireBearer,
  Map<String, String> clashUrls = const {},
  List<String> plans = const [
    '{"id":3,"name":"Standard"}',
    '{"id":4,"name":"Premium"}',
  ],
  String? subInfo = loxTestUserinfo,
}) {
  // The first matching handler wins, so a re-serve must not stack on the last.
  server.reset();
  // Every ProxyOrderService method is behind the backend's accessUser guard, so
  // a call without a bearer token comes back 401 in production. Requiring it
  // here is what catches a call site that forgot to pass one.
  if (requireBearer != null) server.requireBearer(requireBearer);
  server.on((uri) => uri.path.endsWith('/GetProxyOrderList'), (request, _) {
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      '{"orders":[${orders.join(',')}],'
      '"stat":{"total":${orders.length},"active":0,"expired":0}}',
    );
  });
  server.on((uri) => uri.path.endsWith('/GetProxyPlans'), (request, _) {
    request.response.headers.contentType = ContentType.json;
    request.response.write('{"plans":[${plans.join(',')}]}');
  });
  server.on((uri) => uri.path.endsWith('/GetProxyOrder'), (request, captured) {
    final orderId = captured.json['orderId'] as String;
    final clash =
        clashUrls[orderId] ??
        'http://127.0.0.1:${server.port}/api/v1/sub/clash/'
            '$orderId?passwd=pw$orderId';
    request.response.headers.contentType = ContentType.json;
    request.response.write('{"subInfo":{"clash":"$clash"}}');
  });
  server.on((uri) => uri.path.startsWith('/api/v1/sub/clash/'), (request, _) {
    request.response.headers.contentType = ContentType.json;
    if (subInfo != null) {
      request.response.headers.set('subscription-userinfo', subInfo);
    }
    request.response.write('{"proxies":[]}');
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
