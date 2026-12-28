import 'package:fl_clash/lox/lox.dart';

const loxClientService = 'api.v1.ClientService';

/// What a signed-in client shows first, from `GetClientBootstrap`.
final class LoxClientBootstrap {
  const LoxClientBootstrap({
    this.orders = const [],
    this.unreadMessages = 0,
    this.announcements = const [],
  });

  final List<LoxOrder> orders;
  final int unreadMessages;
  final List<LoxNewsPost> announcements;

  static LoxClientBootstrap fromResponse(Map<String, Object?> body) {
    return LoxClientBootstrap(
      orders: [
        for (final item in protoList(body['subscriptions']))
          ?LoxOrder.fromSubscription(protoMessage(item)),
      ],
      unreadMessages: protoInt64(body['unreadMessages']) ?? 0,
      announcements: [
        for (final item in protoList(body['announcements']))
          ?LoxNewsPost.fromJson(protoMessage(item)),
      ]..sort(LoxNewsPost.compareNewestFirst),
    );
  }
}
