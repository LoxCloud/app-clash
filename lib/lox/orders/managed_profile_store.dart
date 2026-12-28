import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';

/// One LoxCloud-managed profile, and the order it came from.
///
/// The mapping is what distinguishes a profile this app created from one the
/// user imported by hand: logout and order expiry may only ever touch these.
final class LoxManagedProfile {
  const LoxManagedProfile({
    required this.orderId,
    required this.profileId,
    this.label = '',
  });

  final String orderId;
  final int profileId;

  /// The label last written, so a rename can be detected without a read.
  final String label;

  Map<String, Object?> toJson() => {
    'orderId': orderId,
    'profileId': profileId,
    'label': label,
  };

  static LoxManagedProfile? fromJson(Object? value) {
    final map = protoMessage(value);
    final orderId = protoString(map['orderId']);
    final profileId = protoInt64(map['profileId']);
    if (orderId == null || orderId.isEmpty || profileId == null) return null;
    return LoxManagedProfile(
      orderId: orderId,
      profileId: profileId,
      label: protoString(map['label']) ?? '',
    );
  }

  LoxManagedProfile copyWith({String? label}) => LoxManagedProfile(
    orderId: orderId,
    profileId: profileId,
    label: label ?? this.label,
  );

  @override
  String toString() => 'LoxManagedProfile($orderId -> $profileId)';
}

/// The persisted `orderId <-> profileId` table.
///
/// Kept in `shared_preferences`, which is right for this and wrong for a
/// credential: it holds ids and labels, never a token and never a subscription
/// URL, because the URL lives on the `Profile` row it belongs to.
final class LoxManagedProfileStore {
  LoxManagedProfileStore({Preferences? preferences})
    : _preferences = preferences ?? Preferences();

  final Preferences _preferences;

  /// The whole table, oldest first.
  Future<List<LoxManagedProfile>> read() async {
    final raw = await _preferences.getLoxManagedProfiles();
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List<Object?>) return const [];
      return [for (final item in decoded) ?LoxManagedProfile.fromJson(item)];
    } on FormatException {
      // A value this app did not write: treat it as an empty table rather than
      // failing every sync.
      return const [];
    }
  }

  Future<void> write(List<LoxManagedProfile> profiles) {
    return _preferences.setLoxManagedProfiles(
      json.encode([for (final profile in profiles) profile.toJson()]),
    );
  }

  /// The profile id for [orderId], or null when the order has none yet.
  Future<int?> profileIdFor(String orderId) async {
    for (final entry in await read()) {
      if (entry.orderId == orderId) return entry.profileId;
    }
    return null;
  }

  /// The order [profileId] was created from, or null when it is not ours.
  Future<String?> orderIdFor(int profileId) async {
    for (final entry in await read()) {
      if (entry.profileId == profileId) return entry.orderId;
    }
    return null;
  }

  /// Adds or replaces the entry for [profile]'s order.
  Future<void> put(LoxManagedProfile profile) async {
    final entries = [...await read()];
    final index = entries.indexWhere(
      (entry) => entry.orderId == profile.orderId,
    );
    if (index == -1) {
      entries.add(profile);
    } else {
      entries[index] = profile;
    }
    await write(entries);
  }

  /// Forgets one order.
  Future<void> remove(String orderId) async {
    final entries = [
      for (final entry in await read())
        if (entry.orderId != orderId) entry,
    ];
    await write(entries);
  }

  /// Forgets every managed profile, which is what logout does.
  Future<void> clear() => _preferences.setLoxManagedProfiles(null);

  /// Whether [profileId] is one of ours.
  Future<bool> isManaged(int profileId) async =>
      await orderIdFor(profileId) != null;
}
