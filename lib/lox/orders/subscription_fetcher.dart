import 'dart:typed_data';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';

/// A subscription as the backend serves it: the Clash YAML, and the
/// `Subscription-Userinfo` header that carries traffic and expiry.
final class LoxSubscription {
  const LoxSubscription({required this.bytes, required this.info});

  final Uint8List bytes;
  final SubscriptionInfo info;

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

/// Downloads a managed subscription through the DIRECT-first transport.
///
/// This is deliberately not `request.getFileResponseForUrl`. That one honours
/// `FlClashHttpOverrides`, so while the proxy runs a subscription refresh would
/// go through the Core — and the moment the user's node is broken, or their plan
/// has expired, that is exactly the path that cannot work. The whole point of a
/// managed subscription is that the app can still fetch it then.
final class LoxSubscriptionFetcher {
  LoxSubscriptionFetcher({required LoxApiClient client}) : _client = client;

  final LoxApiClient _client;

  /// Fetches [url]. Throws a [LoxRpcException] when it cannot.
  ///
  /// The `Subscription-Userinfo` header is parsed with FlClash's own
  /// [SubscriptionInfo.formHString], so the traffic and expiry the profile shows
  /// come from the same parser the rest of the app uses.
  Future<LoxSubscription> fetch(Uri url) async {
    final response = await _client.fetchBytesWithHeaders(url);
    return LoxSubscription(
      bytes: response.bytes,
      info: SubscriptionInfo.formHString(
        response.header('subscription-userinfo'),
      ),
    );
  }
}
