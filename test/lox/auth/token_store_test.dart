import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the platform keystore, so the store's own logic is what runs.
final class _FakeSecureStorage implements FlutterSecureStorage {
  final values = <String, String>{};
  var writes = 0;
  var deletes = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writes++;
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    deletes++;
    values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName} is not used here');
}

LoxSession _session() => LoxSession(
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  expiredAt: DateTime.utc(2099, 1, 2, 3, 4, 5),
  refreshTokenExpiredAt: DateTime.utc(2099, 2, 3, 4, 5, 6),
);

void main() {
  group('the secure store', () {
    test('round-trips a session through the keystore', () async {
      final storage = _FakeSecureStorage();
      final store = SecureLoxTokenStore(storage: storage);

      await store.write(_session());
      final read = await store.read();

      expect(read?.accessToken, 'access-1');
      expect(read?.refreshToken, 'refresh-1');
      expect(read?.expiredAt, DateTime.utc(2099, 1, 2, 3, 4, 5));
      expect(read?.refreshTokenExpiredAt, DateTime.utc(2099, 2, 3, 4, 5, 6));
      expect(storage.writes, 1);
    });

    test('keeps the whole session under one key, as one JSON value', () async {
      final storage = _FakeSecureStorage();
      await SecureLoxTokenStore(storage: storage).write(_session());

      expect(storage.values.keys, ['lox_session']);
      final decoded = json.decode(storage.values.values.single);
      expect(decoded, isA<Map<String, Object?>>());
      expect((decoded as Map)['accessToken'], 'access-1');
    });

    test('reads null when nothing was written', () async {
      expect(
        await SecureLoxTokenStore(storage: _FakeSecureStorage()).read(),
        isNull,
      );
    });

    test(
      'reads null rather than throwing on a value it cannot parse',
      () async {
        final storage = _FakeSecureStorage()
          ..values['lox_session'] = 'not json';
        expect(await SecureLoxTokenStore(storage: storage).read(), isNull);
      },
    );

    test('reads null when a required field is missing', () async {
      final storage = _FakeSecureStorage()
        ..values['lox_session'] = json.encode({'accessToken': 'a'});
      expect(await SecureLoxTokenStore(storage: storage).read(), isNull);
    });

    test('clear deletes the key', () async {
      final storage = _FakeSecureStorage();
      final store = SecureLoxTokenStore(storage: storage);
      await store.write(_session());

      await store.clear();

      expect(await store.read(), isNull);
      expect(storage.deletes, 1);
      expect(storage.values, isEmpty);
    });

    test('a session without an expiry round-trips without one', () async {
      final storage = _FakeSecureStorage();
      final store = SecureLoxTokenStore(storage: storage);
      await store.write(const LoxSession(accessToken: 'a', refreshToken: 'r'));

      final read = await store.read();

      expect(read?.accessToken, 'a');
      expect(read?.expiredAt, isNull);
      expect(read?.refreshTokenExpiredAt, isNull);
    });
  });

  group('no token reaches shared_preferences', () {
    test(
      'the store writes only to the keystore, never to preferences',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final storage = _FakeSecureStorage();
        final store = SecureLoxTokenStore(storage: storage);

        await store.write(_session());
        await store.read();
        await store.clear();

        expect(
          preferences.getKeys(),
          isEmpty,
          reason: 'a token in shared_preferences is a token in plain text',
        );
        for (final key in preferences.getKeys()) {
          final value = preferences.get(key).toString();
          expect(value, isNot(contains('access-1')));
          expect(value, isNot(contains('refresh-1')));
        }
      },
    );

    test('the app preferences object never holds a session key', () async {
      // The preference keys the app owns are listed in constant.dart; none of
      // them may be a place a session is kept.
      for (final key in [
        clashConfigKey,
        configKey,
        systemDnsRecordKey,
        bootRecordKey,
        sharedStateKey,
        hostCredentialKey,
        loxApiBaseUrlKey,
      ]) {
        expect(key.toLowerCase(), isNot(contains('token')));
        expect(key.toLowerCase(), isNot(contains('session')));
        expect(key.toLowerCase(), isNot(contains('refresh')));
      }
    });
  });

  group('the session model', () {
    test('reads the AuthResponse, with int64 as strings', () {
      final session = LoxSession.fromAuthResponse({
        'token': 'a',
        'refreshToken': 'r',
        'expiredAt': '4070908800',
        'refreshTokenExpiredAt': '4073494400',
      });

      expect(session?.accessToken, 'a');
      expect(session?.refreshToken, 'r');
      expect(session?.expiredAt, DateTime.utc(2099, 1, 1));
      expect(session?.refreshTokenExpiredAt, isNotNull);
    });

    test('is null when either token is missing', () {
      expect(LoxSession.fromAuthResponse({'token': 'a'}), isNull);
      expect(LoxSession.fromAuthResponse({'refreshToken': 'r'}), isNull);
      expect(
        LoxSession.fromAuthResponse({'token': '', 'refreshToken': 'r'}),
        isNull,
      );
    });

    test('reads a numeric int64 too', () {
      final session = LoxSession.fromAuthResponse({
        'token': 'a',
        'refreshToken': 'r',
        'expiredAt': 4070908800,
      });

      expect(session?.expiredAt, DateTime.utc(2099, 1, 1));
    });

    test('treats an absurd or zero timestamp as absent', () {
      final session = LoxSession.fromAuthResponse({
        'token': 'a',
        'refreshToken': 'r',
        'expiredAt': '0',
      });

      expect(session?.expiredAt, isNull);
    });

    test('knows when the access token is expired or about to be', () {
      final now = DateTime.utc(2026, 12, 26, 12);
      final session = LoxSession(
        accessToken: 'a',
        refreshToken: 'r',
        expiredAt: now.add(const Duration(minutes: 1)),
      );

      expect(session.isAccessExpired(now), isFalse);
      expect(session.isAccessExpiring(now), isTrue);
      expect(
        session.isAccessExpiring(now, window: const Duration(seconds: 30)),
        isFalse,
      );
      expect(
        session.isAccessExpired(now.add(const Duration(minutes: 2))),
        isTrue,
      );
    });

    test('treats a session with no expiry as live', () {
      const session = LoxSession(accessToken: 'a', refreshToken: 'r');
      final now = DateTime.utc(2026);

      expect(session.isAccessExpired(now), isFalse);
      expect(session.isAccessExpiring(now), isFalse);
      expect(session.isRefreshExpired(now), isFalse);
    });

    test('knows when the refresh token expired', () {
      final now = DateTime.utc(2026);
      final session = LoxSession(
        accessToken: 'a',
        refreshToken: 'r',
        refreshTokenExpiredAt: DateTime.utc(2000),
      );

      expect(session.isRefreshExpired(now), isTrue);
    });

    test('never prints a token', () {
      final session = _session();
      final text = session.toString();

      expect(text, isNot(contains('access-1')));
      expect(text, isNot(contains('refresh-1')));
      expect(text, contains('«redacted»'));
    });
  });

  group('the in-memory store', () {
    test('counts its clears, so a logout path can be asserted', () async {
      final store = InMemoryLoxTokenStore(_session());

      await store.clear();
      await store.clear();

      expect(store.clears, 2);
      expect(await store.read(), isNull);
    });
  });
}
