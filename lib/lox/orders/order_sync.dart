import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/error_message.dart';
import 'package:fl_clash/lox/lox.dart';

/// What the account page shows about orders, after a sync.
final class LoxOrderState {
  const LoxOrderState({
    this.orders = const [],
    this.unreadMessages = 0,
    this.announcements = const [],
    this.managed = const [],
    this.syncing = false,
    this.synced = false,
    this.error,
  });

  /// Every order the backend reported, active or not.
  final List<LoxOrder> orders;

  final int unreadMessages;

  final List<LoxNewsPost> announcements;

  /// The managed profiles currently in place.
  final List<LoxManagedProfile> managed;

  final bool syncing;

  /// Whether [orders] is what the backend answered, so an empty list means no
  /// plan.
  final bool synced;

  /// A message safe to show. Never carries a subscription URL.
  final String? error;

  Iterable<LoxOrder> get activeOrders => orders.where((o) => o.isActive);

  Iterable<LoxOrder> get inactiveOrders => orders.where((o) => o.isInactive);

  /// True when the account has no order at all, which is the "buy a plan" case.
  bool get isEmpty => orders.isEmpty;

  /// True when orders exist but none is usable, which is the "renew" case.
  bool get hasOnlyInactive => orders.isNotEmpty && activeOrders.isEmpty;

  LoxOrderState copyWith({
    List<LoxOrder>? orders,
    int? unreadMessages,
    List<LoxNewsPost>? announcements,
    List<LoxManagedProfile>? managed,
    bool? syncing,
    bool? synced,
    String? error,
    bool clearError = false,
  }) {
    return LoxOrderState(
      orders: orders ?? this.orders,
      unreadMessages: unreadMessages ?? this.unreadMessages,
      announcements: announcements ?? this.announcements,
      managed: managed ?? this.managed,
      syncing: syncing ?? this.syncing,
      synced: synced ?? this.synced,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// A managed profile the sync wants written.
///
/// The service decides what should exist; [LoxProfileWriter] puts it in FlClash's
/// own profile layer. Splitting them is what lets the sync rules be tested
/// without a database.
final class LoxProfileDraft {
  const LoxProfileDraft({
    required this.orderId,
    required this.label,
    required this.url,
    required this.subscription,
    this.profileId,
  });

  final String orderId;
  final String label;

  /// The subscription URL, which carries a `passwd` parameter. Never logged;
  /// [toString] redacts it.
  final Uri url;

  final LoxSubscription subscription;

  /// The existing profile to update, or null to create one.
  final int? profileId;

  @override
  String toString() =>
      'LoxProfileDraft($orderId, $label, ${redactLoxUrl(url)})';
}

/// The write side of the sync: FlClash's profile layer.
abstract interface class LoxProfileWriter {
  /// The config on disk, or null when the profile or its file is gone.
  Future<Uint8List?> read(int profileId);

  /// Creates or updates the profile for [draft], returning its id. A draft with
  /// no content updates everything but the config file.
  Future<int> write(LoxProfileDraft draft);

  /// Deletes the profile, its config file and its side effects.
  Future<void> delete(int profileId);

  /// The id of the profile currently selected, or null.
  int? get selectedProfileId;

  /// Selects [profileId].
  void select(int profileId);

  /// Whether the running proxy is using [profileId].
  bool isProxyUsing(int profileId);

  /// Stops the proxy. Called before a managed profile it uses is deleted.
  Future<void> stopProxy();
}

/// Reads the current access token, or null when nobody is logged in.
typedef LoxAccessTokenProvider = String? Function();

/// Syncs LoxCloud orders into FlClash's profile layer.
final class LoxOrderSync {
  LoxOrderSync({
    required LoxApiClient client,
    required LoxProfileWriter writer,
    required LoxManagedProfileStore store,
    LoxSubscriptionFetcher? fetcher,
    LoxAccessTokenProvider? accessToken,
  }) : _client = client,
       _writer = writer,
       _store = store,
       _fetcher =
           fetcher ??
           LoxSubscriptionFetcher(client: client, accessToken: accessToken),
       _accessToken = accessToken;

  final LoxApiClient _client;

  /// The token to send, read fresh for each request so a refresh that happened
  /// mid-sync is picked up.
  ///
  /// A call without it comes back 401, and each 401 spends the one-shot refresh
  /// token, so it is not left to the client's retry.
  final LoxAccessTokenProvider? _accessToken;

  String? get _token => _accessToken?.call();
  final LoxProfileWriter _writer;
  final LoxManagedProfileStore _store;
  final LoxSubscriptionFetcher _fetcher;

  /// Fetches the orders, syncs the active ones, and returns the state to show.
  ///
  /// One order failing to sync does not fail the whole run: the others still
  /// land, and the state carries the first message. A total failure — the list
  /// call itself — comes back as [LoxOrderState.error] with nothing changed.
  Future<LoxOrderState> sync() async {
    final LoxClientBootstrap bootstrap;
    try {
      bootstrap = LoxClientBootstrap.fromResponse(
        await _client.unary(
          loxClientService,
          'GetClientBootstrap',
          accessToken: _token,
        ),
      );
    } on LoxRpcException catch (error) {
      return LoxOrderState(
        managed: await _store.read(),
        error: error.isTransportFailure
            ? currentAppLocalizations.loxNewsUnreachable
            : error.message,
      );
    }
    final existing = {
      for (final entry in await _store.read()) entry.orderId: entry,
    };
    final kept = <LoxManagedProfile>[];
    String? failure;

    for (final order in bootstrap.orders.where((order) => order.isActive)) {
      final label = order.label.isEmpty ? 'LoxCloud #${order.id}' : order.label;
      try {
        final draft = await _draftFor(order, label, existing[order.id]);
        final profileId = await _writer.write(draft);
        final entry = LoxManagedProfile(
          orderId: order.id,
          profileId: profileId,
          label: label,
        );
        await _store.put(entry);
        kept.add(entry);
      } on LoxRpcException catch (error) {
        failure ??= error.isTransportFailure
            ? currentAppLocalizations.loxSubscriptionFailed(order.id)
            : error.message;
        // The profile keeps whatever it had; the order is not dropped.
        if (existing[order.id] case final entry?) kept.add(entry);
      } on Exception catch (error) {
        failure ??= userFacingErrorMessage(error, currentAppLocalizations);
        if (existing[order.id] case final entry?) kept.add(entry);
      }
    }

    // Anything no longer active is removed, after the proxy stops using it.
    for (final entry in existing.values) {
      if (kept.any((kept) => kept.orderId == entry.orderId)) continue;
      await _removeManaged(entry);
    }

    final managed = await _store.read();
    _selectIfNeeded(managed);
    return LoxOrderState(
      orders: bootstrap.orders,
      unreadMessages: bootstrap.unreadMessages,
      announcements: bootstrap.announcements,
      managed: managed,
      synced: true,
      error: failure,
    );
  }

  /// Deletes every managed profile, keeping the user's own.
  ///
  /// This is the logout path. The proxy is stopped first when it is running on a
  /// managed profile, because deleting the config out from under a live tunnel
  /// leaves the Core reading a file that is gone.
  Future<void> removeAll() async {
    final entries = await _store.read();
    if (entries.isEmpty) {
      await _store.clear();
      return;
    }
    final managedIds = {for (final entry in entries) entry.profileId};
    if (_writer.selectedProfileId case final selected?
        when managedIds.contains(selected) && _writer.isProxyUsing(selected)) {
      await _writer.stopProxy();
    }
    for (final entry in entries) {
      await _writer.delete(entry.profileId);
    }
    await _store.clear();
    // The writer clears a selection that pointed at a deleted profile, so there
    // is nothing left to reset here.
  }

  Future<LoxProfileDraft> _draftFor(
    LoxOrder order,
    String label,
    LoxManagedProfile? existing,
  ) async {
    if (order.clashUrl.isEmpty) {
      throw LoxRpcException(
        connectCode: LoxConnectCode.notFound,
        message: currentAppLocalizations.loxNoSubscription,
      );
    }
    final profileId = existing?.profileId;
    final held = profileId == null ? null : await _writer.read(profileId);
    return LoxProfileDraft(
      orderId: order.id,
      label: label,
      url: Uri.parse(order.clashUrl),
      subscription: await _fetcher.fetch(order.id, held: held),
      profileId: profileId,
    );
  }

  Future<void> _removeManaged(LoxManagedProfile entry) async {
    if (_writer.selectedProfileId == entry.profileId &&
        _writer.isProxyUsing(entry.profileId)) {
      await _writer.stopProxy();
    }
    await _writer.delete(entry.profileId);
    await _store.remove(entry.orderId);
  }

  /// Picks the first managed profile when nothing is selected, or when the
  /// selection points at a profile that no longer exists.
  void _selectIfNeeded(List<LoxManagedProfile> managed) {
    if (managed.isEmpty) return;
    final selected = _writer.selectedProfileId;
    if (selected == null) {
      _writer.select(managed.first.profileId);
    }
  }
}
