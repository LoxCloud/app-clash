import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/future.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/string.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Preferences {
  static Preferences? _instance;
  var _store = ResolveOnce(_open);

  Future<bool> get isInit async => await _store.value != null;

  Preferences._internal();

  static Future<SharedPreferences?> _open() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  Future<void> rebind() async {
    _store = ResolveOnce(_open);
    await _store.value;
  }

  factory Preferences() {
    _instance ??= Preferences._internal();
    return _instance!;
  }

  Future<int> getVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('version') ?? 0;
  }

  Future<void> setVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('version', version);
  }

  Future<int> getUpgradeVersion() async {
    final preferences = await _store.value;
    return preferences?.getInt('upgradeVersion') ?? 0;
  }

  Future<void> setUpgradeVersion(int version) async {
    final preferences = await _store.value;
    await preferences?.setInt('upgradeVersion', version);
  }

  /// Keeps the `setupParams` an older app saved: until the Core has saved an
  /// apply of its own, an Android start without Flutter runs those.
  Future<void> saveShareState(SharedState shareState) async {
    final preferences = await _store.value;
    if (preferences == null) return;
    final state = shareState.toJson();
    try {
      if (json.decode(preferences.getString(sharedStateKey) ?? '{}') case {
        'setupParams': final Object params,
      }) {
        state['setupParams'] = params;
      }
    } on FormatException catch (e) {
      commonPrint.log(
        'shared state: invalid JSON: $e',
        logLevel: LogLevel.warning,
      );
    }
    await preferences.setString(sharedStateKey, json.encode(state));
  }

  /// Stored apart from the config, so a backup never carries it and a
  /// restored install makes its own.
  Future<String> getHostCredential() async {
    final preferences = await _store.value;
    final stored = preferences?.getString(hostCredentialKey);
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    final created = '${generateRandomSecret(16)}:${generateRandomSecret(32)}';
    await preferences?.setString(hostCredentialKey, created);
    return created;
  }

  Future<Map<String, Object?>?> getConfigMap() async {
    try {
      final preferences = await _store.value;
      final configString = preferences?.getString(configKey);
      if (configString == null) return null;
      final Map<String, Object?>? configMap = json.decode(configString);
      return configMap;
    } catch (e) {
      commonPrint.log(
        'getConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<Map<String, Object?>?> getClashConfigMap() async {
    try {
      final preferences = await _store.value;
      final clashConfigString = preferences?.getString(clashConfigKey);
      if (clashConfigString == null) return null;
      return json.decode(clashConfigString);
    } catch (e) {
      commonPrint.log(
        'getClashConfigMap error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearClashConfig() async {
    try {
      final preferences = await _store.value;
      await preferences?.remove(clashConfigKey);
      return;
    } catch (e) {
      commonPrint.log(
        'clearClashConfig error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return;
    }
  }

  Future<bool> saveConfig(Config config) async {
    final preferences = await _store.value;
    return preferences?.setString(configKey, json.encode(config)) ?? false;
  }

  Future<SystemDnsRecord?> getSystemDnsRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(systemDnsRecordKey);
      if (raw == null) {
        return null;
      }
      return SystemDnsRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getSystemDnsRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> clearSystemDnsRecord() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.remove(systemDnsRecordKey);
  }

  Future<BootRecord?> getBootRecord() async {
    try {
      final sharedPreferencesIns = await _store.value;
      final raw = sharedPreferencesIns?.getString(bootRecordKey);
      if (raw == null) {
        return null;
      }
      return BootRecord.fromJson(json.decode(raw));
    } catch (e) {
      commonPrint.log(
        'getBootRecord error ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }

  Future<void> saveBootRecord(BootRecord record) async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.setString(bootRecordKey, json.encode(record));
  }

  /// The API base URL the user chose, or null when the build's own is in use.
  ///
  /// Stored apart from the config for the same reason as the host credential:
  /// a backup taken on one deployment must not redirect a restore on another.
  Future<String?> getLoxApiBaseUrl() async {
    final store = await _store.value;
    return store?.getString(loxApiBaseUrlKey);
  }

  Future<void> setLoxApiBaseUrl(String? value) async {
    final store = await _store.value;
    if (value == null || value.isEmpty) {
      await store?.remove(loxApiBaseUrlKey);
      return;
    }
    await store?.setString(loxApiBaseUrlKey, value);
  }

  /// The `orderId <-> profileId` table for LoxCloud-managed profiles.
  ///
  /// Ids and labels only: the subscription URL lives on the profile row it
  /// belongs to, and a token is never written here.
  Future<String?> getLoxManagedProfiles() async {
    final store = await _store.value;
    return store?.getString(loxManagedProfilesKey);
  }

  Future<void> setLoxManagedProfiles(String? value) async {
    final store = await _store.value;
    if (value == null || value.isEmpty) {
      await store?.remove(loxManagedProfilesKey);
      return;
    }
    await store?.setString(loxManagedProfilesKey, value);
  }

  Future<String?> getLoxTable(String key) async {
    final store = await _store.value;
    return store?.getString(key);
  }

  Future<void> setLoxTable(String key, String value) async {
    final store = await _store.value;
    await store?.setString(key, value);
  }

  Future<String?> getLoxApiEndpoints() async {
    final store = await _store.value;
    return store?.getString(loxApiEndpointsKey);
  }

  Future<void> setLoxApiEndpoints(String value) async {
    final store = await _store.value;
    await store?.setString(loxApiEndpointsKey, value);
  }

  Future<void> clearPreferences() async {
    final sharedPreferencesIns = await _store.value;
    await sharedPreferencesIns?.clear();
  }
}

final preferences = Preferences();
