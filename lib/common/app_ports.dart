import 'dart:typed_data';
import 'dart:ui' show Brightness, Color;

import 'package:fl_clash/common/provider_reader.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/widgets.dart' show BuildContext;

abstract interface class WindowPort {
  Future<WindowProps?> captureNormalGeometry(WindowProps current);

  /// Returns the opacity the sidebar keeps its own color at over the backdrop
  /// now drawn behind the content, or null when none is drawn.
  Future<double?> setBlur({
    required bool enabled,
    required Brightness brightness,
    required Color tint,
  });

  Future<void> show();

  Future<void> hide();

  Future<void> toggle();

  Future<void> close();

  void forceExit();
}

abstract interface class TrayPort {
  bool get listsGroups;

  Future<void> shutdown();

  Future<void> update({
    required TrayState trayState,
    required Traffic traffic,
    required ProviderReader read,
  });
}

abstract interface class NavigationPort {
  List<NavigationItem> getItems({bool openLogs});

  /// Opens the profiles page in the account tab, or closes what covers it.
  void showProfiles();

  Future<void> editProfile(BuildContext context, Profile profile);
}

/// Fetches a subscription the app owns, bypassing the Core's proxy.
///
/// A LoxCloud-managed profile must be refreshable while the proxy is running on
/// a broken node — the one moment the plain path cannot work. The provider layer
/// binds this; `ProfilesAction` calls it instead of `Profile.refresh` for a
/// profile the LoxCloud store knows about.
abstract interface class ManagedSubscriptionPort {
  /// Whether [profileId] is a profile this app manages.
  Future<bool> isManaged(int profileId);

  /// Downloads the config of [profileId] with its traffic and expiry, or throws
  /// when it cannot. The bytes are null when the config on disk is current.
  Future<({Uint8List? bytes, SubscriptionInfo info})> fetch(int profileId);
}

typedef LogPort = void Function(Log log);

ManagedSubscriptionPort? managedSubscriptionPort;

WindowPort? windowPort;
TrayPort? trayPort;
NavigationPort? navigationPort;
LogPort? logPort;
