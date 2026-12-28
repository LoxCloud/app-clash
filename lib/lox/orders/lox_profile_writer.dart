import 'dart:typed_data';

import 'package:fl_clash/lox/lines/lox_line_providers.dart';
import 'package:fl_clash/lox/orders/order_sync.dart';
import 'package:fl_clash/lox/rpc_exception.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The [LoxProfileWriter] that puts a managed subscription into FlClash's own
/// profile layer.
///
/// It goes through `ProfilesAction.saveContent`, so the YAML is validated by the
/// Core exactly as a hand-imported subscription is, and the profile then behaves
/// like any other: connection start/stop, node switching, group latency tests and
/// the `Subscription-Userinfo` display all keep working, because nothing about
/// them is special-cased for LoxCloud.
final class LoxRiverpodProfileWriter implements LoxProfileWriter {
  LoxRiverpodProfileWriter(this._ref);

  final Ref _ref;

  ProfilesAction get _profiles => _ref.read(profilesActionProvider.notifier);

  @override
  Future<Uint8List?> read(int profileId) async {
    final profile = _ref.read(profilesProvider).getProfile(profileId);
    if (profile == null) return null;
    final file = await profile.file;
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<int> write(LoxProfileDraft draft) async {
    final profileId = await _write(draft);
    await _ref
        .read(loxLinesProvider.notifier)
        .save(profileId, draft.subscription.lines);
    return profileId;
  }

  Future<int> _write(LoxProfileDraft draft) async {
    final existingId = draft.profileId;
    final bytes = draft.subscription.bytes;
    final current = existingId == null
        ? null
        : _ref.read(profilesProvider).getProfile(existingId);
    if (current == null) {
      if (bytes == null) {
        throw const LoxRpcException(
          connectCode: LoxConnectCode.aborted,
          message: 'The profile was deleted while it was syncing.',
        );
      }
      final created =
          Profile.normal(
            url: draft.url.toString(),
            label: draft.label,
          ).copyWith(
            autoUpdate: true,
            // The first sync already has the header, so the profile shows its
            // traffic and expiry without waiting for a second refresh.
            subscriptionInfo: draft.subscription.info,
            lastUpdateDate: DateTime.now(),
          );
      // saveContent validates through the Core and writes the config file, so
      // the profile is usable the moment it lands.
      await _profiles.saveContent(created, bytes);
      _applyIfSelected(created.id);
      return created.id;
    }
    // An update keeps everything the user chose — selectedMap above all — and
    // replaces only what the order now says.
    final updated = current.copyWith(
      url: draft.url.toString(),
      label: draft.label,
      subscriptionInfo: draft.subscription.info,
      lastUpdateDate: DateTime.now(),
    );
    if (bytes == null) {
      _profiles.putProfile(updated);
      return updated.id;
    }
    await _profiles.saveContent(updated, bytes);
    _applyIfSelected(updated.id);
    return updated.id;
  }

  /// Tells the Core to reload when the profile it is running has new content.
  ///
  /// Without this the tunnel keeps serving the config it started with, so a
  /// refreshed subscription would not take effect until the user restarted the
  /// connection by hand.
  void _applyIfSelected(int profileId) {
    if (_ref.read(currentProfileIdProvider) != profileId) return;
    _ref.read(setupActionProvider.notifier).applyProfileDebounce(silence: true);
  }

  @override
  Future<void> delete(int profileId) => _profiles.deleteProfile(profileId);

  @override
  int? get selectedProfileId => _ref.read(currentProfileIdProvider);

  @override
  void select(int profileId) {
    _ref.read(currentProfileIdProvider.notifier).value = profileId;
  }

  @override
  bool isProxyUsing(int profileId) {
    return _ref.read(isStartProvider) &&
        _ref.read(currentProfileIdProvider) == profileId;
  }

  @override
  Future<void> stopProxy() async {
    await _ref.read(setupActionProvider.notifier).setRunning(false);
  }
}
