import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'lox_session.dart';

/// Where a session is kept between launches.
///
/// The tokens are credentials, so this is the only place they may be written:
/// never `shared_preferences`, never a Drift table, never a log line. The
/// shipped implementation is [SecureLoxTokenStore], which goes to the
/// platform's own keystore; tests use [InMemoryLoxTokenStore].
abstract interface class LoxTokenStore {
  /// The stored session, or null when nobody is logged in.
  Future<LoxSession?> read();

  /// Replaces the stored session.
  Future<void> write(LoxSession session);

  /// Removes it. Must succeed even when nothing was stored.
  Future<void> clear();
}

/// The platform keystore: Keychain on macOS, Keystore on Android, DPAPI on
/// Windows and libsecret on Linux.
///
/// All of it lives under one key as one JSON value, so a write is atomic and a
/// half-written session cannot be read back.
final class SecureLoxTokenStore implements LoxTokenStore {
  /// The defaults are already the strong ones: AES-GCM with RSA-OAEP key
  /// wrapping on Android, the Keychain on macOS, DPAPI on Windows and libsecret
  /// on Linux.
  SecureLoxTokenStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'lox_session';

  final FlutterSecureStorage _storage;

  @override
  Future<LoxSession?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map<String, Object?>) return null;
      final access = decoded['accessToken'];
      final refresh = decoded['refreshToken'];
      if (access is! String || refresh is! String) return null;
      return LoxSession(
        accessToken: access,
        refreshToken: refresh,
        expiredAt: _date(decoded['expiredAt']),
        refreshTokenExpiredAt: _date(decoded['refreshTokenExpiredAt']),
      );
    } on FormatException {
      // A value this app did not write, or one a crash truncated: treat it as
      // no session rather than failing every launch.
      return null;
    }
  }

  @override
  Future<void> write(LoxSession session) {
    return _storage.write(
      key: _key,
      value: json.encode({
        'accessToken': session.accessToken,
        'refreshToken': session.refreshToken,
        if (session.expiredAt case final expiry?)
          'expiredAt': expiry.toIso8601String(),
        if (session.refreshTokenExpiredAt case final expiry?)
          'refreshTokenExpiredAt': expiry.toIso8601String(),
      }),
    );
  }

  @override
  Future<void> clear() => _storage.delete(key: _key);

  static DateTime? _date(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toUtc();
  }
}

/// A store that keeps the session in memory, for tests and for a platform whose
/// keystore is unavailable.
///
/// Nothing is written to disk, so a session put here does not survive the
/// process. That is the point in a test, and an acceptable degradation in the
/// app: the user logs in again rather than the token landing somewhere
/// unencrypted.
final class InMemoryLoxTokenStore implements LoxTokenStore {
  InMemoryLoxTokenStore([this._session]);

  LoxSession? _session;

  /// How many times the store was cleared, so a test can assert the logout
  /// path really reached it.
  int clears = 0;

  @override
  Future<LoxSession?> read() async => _session;

  @override
  Future<void> write(LoxSession session) async => _session = session;

  @override
  Future<void> clear() async {
    clears++;
    _session = null;
  }
}
