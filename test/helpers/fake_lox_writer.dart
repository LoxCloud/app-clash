import 'dart:typed_data';

import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';

/// A [LoxProfileWriter] that records what the sync asked for, without a
/// database or a Core.
///
/// The sync's rules — which orders become profiles, how they are named, what is
/// removed, whether the proxy is stopped first — are what these tests are about,
/// so the writer stays a plain recorder.
final class FakeLoxProfileWriter implements LoxProfileWriter {
  FakeLoxProfileWriter({this.selectedProfileId});

  /// The profiles that exist, by id.
  final profiles = <int, LoxProfileDraft>{};

  /// The label last written for each profile id.
  final labels = <int, String>{};

  /// What each profile has on disk.
  final files = <int, Uint8List>{};

  /// Thrown by [write], as the Core does for a config it refuses.
  Exception? writeError;

  /// Ids the sync deleted, in order.
  final deleted = <int>[];

  /// How many times the proxy was stopped, and for which profile.
  final stoppedFor = <int>[];

  /// Whether the proxy is considered to be running on the selected profile.
  var proxyRunning = false;

  /// Profile ids the proxy is running on, when it is not the selected one.
  final proxyUsing = <int>{};

  /// Ids this writer hands out. Starts well clear of the ids a test seeds by
  /// hand, so a seeded profile and a created one cannot collide.
  var _nextId = 500;

  @override
  int? selectedProfileId;

  @override
  Future<Uint8List?> read(int profileId) async => files[profileId];

  @override
  Future<int> write(LoxProfileDraft draft) async {
    if (writeError case final error?) throw error;
    final id = draft.profileId ?? _nextId++;
    if (draft.subscription.bytes case final bytes?) files[id] = bytes;
    profiles[id] = draft;
    labels[id] = draft.label;
    return id;
  }

  @override
  Future<void> delete(int profileId) async {
    deleted.add(profileId);
    profiles.remove(profileId);
    labels.remove(profileId);
    files.remove(profileId);
    proxyUsing.remove(profileId);
    if (selectedProfileId == profileId) selectedProfileId = null;
  }

  @override
  void select(int profileId) => selectedProfileId = profileId;

  @override
  bool isProxyUsing(int profileId) =>
      proxyRunning &&
      (proxyUsing.contains(profileId) || selectedProfileId == profileId);

  @override
  Future<void> stopProxy() async {
    proxyRunning = false;
    if (selectedProfileId case final selected?) stoppedFor.add(selected);
  }

  /// Seeds a profile that already exists, as a previous sync would have left it.
  int seed({
    required String orderId,
    required String label,
    Map<String, String> selectedMap = const {},
  }) {
    final id = _nextId++;
    profiles[id] = LoxProfileDraft(
      orderId: orderId,
      label: label,
      url: Uri.parse('https://sub.test/api/v1/sub/clash/$orderId'),
      subscription: LoxSubscription(
        bytes: Uint8List(0),
        info: const SubscriptionInfo(),
      ),
      profileId: id,
    );
    labels[id] = label;
    return id;
  }
}
