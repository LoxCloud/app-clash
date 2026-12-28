import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';

final class LoxSubscription {
  const LoxSubscription({
    required this.bytes,
    required this.info,
    this.lines = const {},
  });

  /// Null when the copy the caller holds is still current.
  final Uint8List? bytes;
  final SubscriptionInfo info;

  /// By proxy name. Sent even when [bytes] is null.
  final Map<String, LoxLine> lines;

  /// What is left of the plan's traffic, in bytes, or null when the backend did
  /// not report a cap.
  int? get remaining {
    if (info.total <= 0) return null;
    final used = info.upload + info.download;
    final left = info.total - used;
    return left < 0 ? 0 : left;
  }

  /// When the plan runs out, or null when the backend did not say.
  DateTime? get expiresAt => info.expireDate;
}

/// The backend's ETag is the SHA-256 of the profile. Derived from the file, not
/// stored, so one that is gone or edited by hand is downloaded in full.
String loxProfileEtag(List<int> bytes) => '"${sha256.convert(bytes)}"';

/// Downloads a managed profile through the DIRECT-first transport.
///
/// This is deliberately not `request.getFileResponseForUrl`. That one honours
/// `FlClashHttpOverrides`, so while the proxy runs a subscription refresh would
/// go through the Core — and the moment the user's node is broken, or their plan
/// has expired, that is exactly the path that cannot work. The whole point of a
/// managed subscription is that the app can still fetch it then.
final class LoxSubscriptionFetcher {
  LoxSubscriptionFetcher({
    required LoxApiClient client,
    FutureOr<String?> Function()? accessToken,
  }) : _client = client,
       _accessToken = accessToken;

  final LoxApiClient _client;
  final FutureOr<String?> Function()? _accessToken;

  /// Throws a [LoxRpcException] when it cannot.
  Future<LoxSubscription> fetch(String orderId, {Uint8List? held}) async {
    final body = await _client.unary(
      loxClientService,
      'FetchClashProfile',
      body: {
        'orderId': orderId,
        if (held != null) 'ifNoneMatch': loxProfileEtag(held),
        'profileMode': 'CLIENT_PROFILE_MODE_APP_MANAGED',
      },
      accessToken: await _accessToken?.call(),
    );
    final info = protoMessage(body['subscriptionInfo']);
    final notModified = protoBool(body['notModified']) ?? false;
    final yaml = protoString(body['profileYaml']) ?? '';
    if (!notModified && yaml.isEmpty) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.internal,
        message: 'The server sent an empty profile.',
      );
    }
    return LoxSubscription(
      bytes: notModified ? null : utf8.encode(yaml),
      info: SubscriptionInfo(
        upload: protoInt64(info['upload']) ?? 0,
        download: protoInt64(info['download']) ?? 0,
        total: protoInt64(info['total']) ?? 0,
        expire: protoInt64(info['expireAt']) ?? 0,
      ),
      lines: LoxLine.fromNodeMeta(body['nodeMeta']),
    );
  }
}
