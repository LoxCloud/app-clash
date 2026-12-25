import 'package:flutter/foundation.dart';

/// A logged-in LoxCloud session, as the backend hands it out.
///
/// Holds the access token and the refresh token, which is single-use: the
/// backend deletes the old one the moment it is redeemed. Nothing here is ever
/// printed; [toString] is redacted for that reason.
@immutable
final class LoxSession {
  const LoxSession({
    required this.accessToken,
    required this.refreshToken,
    this.expiredAt,
    this.refreshTokenExpiredAt,
  });

  final String accessToken;
  final String refreshToken;

  /// When [accessToken] stops working. Null when the backend did not say.
  final DateTime? expiredAt;

  /// When [refreshToken] stops working.
  final DateTime? refreshTokenExpiredAt;

  /// Whether [accessToken] has expired, with [now] injectable for tests.
  ///
  /// A session with no expiry is treated as live: the backend is the authority,
  /// and a 401 still triggers the refresh path.
  bool isAccessExpired(DateTime now) {
    final expiry = expiredAt;
    return expiry != null && !expiry.isAfter(now);
  }

  /// Whether [accessToken] expires within [window], which is when a proactive
  /// refresh is worth doing instead of letting the call fail first.
  bool isAccessExpiring(
    DateTime now, {
    Duration window = const Duration(minutes: 2),
  }) {
    final expiry = expiredAt;
    return expiry != null && !expiry.isAfter(now.add(window));
  }

  /// Whether [refreshToken] has expired, which means the session is over.
  bool isRefreshExpired(DateTime now) {
    final expiry = refreshTokenExpiredAt;
    return expiry != null && !expiry.isAfter(now);
  }

  LoxSession copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? expiredAt,
    DateTime? refreshTokenExpiredAt,
  }) {
    return LoxSession(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiredAt: expiredAt ?? this.expiredAt,
      refreshTokenExpiredAt:
          refreshTokenExpiredAt ?? this.refreshTokenExpiredAt,
    );
  }

  /// Reads an `AuthResponse`. Both `expiredAt` and `refreshTokenExpiredAt` are
  /// `int64`, so Proto3 JSON writes them as strings.
  static LoxSession? fromAuthResponse(Map<String, Object?> body) {
    final access = _nonEmpty(body['token']);
    final refresh = _nonEmpty(body['refreshToken']);
    if (access == null || refresh == null) return null;
    return LoxSession(
      accessToken: access,
      refreshToken: refresh,
      expiredAt: _seconds(body['expiredAt']),
      refreshTokenExpiredAt: _seconds(body['refreshTokenExpiredAt']),
    );
  }

  static String? _nonEmpty(Object? value) {
    if (value is! String || value.isEmpty) return null;
    return value;
  }

  /// A unix timestamp in seconds, as Proto3 JSON writes an `int64`.
  static DateTime? _seconds(Object? value) {
    final seconds = switch (value) {
      final String text => int.tryParse(text.trim()),
      final int number => number,
      _ => null,
    };
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  /// Never prints a token: this object reaches logs through provider state.
  @override
  String toString() =>
      'LoxSession(access: «redacted», refresh: «redacted», '
      'expiredAt: $expiredAt)';
}
