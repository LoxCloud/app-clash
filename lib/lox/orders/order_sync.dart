import 'package:fl_clash/lox/lox.dart';

/// What the account page shows about orders, after a sync.
final class LoxOrderState {
  const LoxOrderState({
    this.orders = const [],
    this.stats = const LoxOrderStats(),
    this.managed = const [],
    this.syncing = false,
    this.error,
  });

  /// Every order the backend reported, active or not.
  final List<LoxOrder> orders;

  final LoxOrderStats stats;

  /// The managed profiles currently in place.
  final List<LoxManagedProfile> managed;

  final bool syncing;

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
    LoxOrderStats? stats,
    List<LoxManagedProfile>? managed,
    bool? syncing,
    String? error,
    bool clearError = false,
  }) {
    return LoxOrderState(
      orders: orders ?? this.orders,
      stats: stats ?? this.stats,
      managed: managed ?? this.managed,
      syncing: syncing ?? this.syncing,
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
  /// Creates or updates the profile for [draft], returning its id.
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
       _fetcher = fetcher ?? LoxSubscriptionFetcher(client: client),
       _accessToken = accessToken;

  static const _orderService = 'api.v1.ProxyOrderService';

  final LoxApiClient _client;

  /// The token to send with the order calls, read fresh for each request so a
  /// refresh that happened mid-sync is picked up.
  ///
  /// Every `ProxyOrderService` method is behind the backend's `accessUser`
  /// guard, so a call without this comes back 401 — and each 401 would also
  /// spend the one-shot refresh token, which is why the token is read here
  /// rather than left to the client's retry.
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
    final LoxOrderList list;
    try {
      list = LoxOrderList.fromResponse(
        await _client.unary(
          _orderService,
          'GetProxyOrderList',
          accessToken: _token,
        ),
      );
    } on LoxRpcException catch (error) {
      return LoxOrderState(
        managed: await _store.read(),
        error: error.isTransportFailure
            ? 'Could not reach LoxCloud. Check your connection.'
            : error.message,
      );
    }
    final planNames = await _planNames();
    final existing = {
      for (final entry in await _store.read()) entry.orderId: entry,
    };
    final kept = <LoxManagedProfile>[];
    String? failure;

    for (final order in list.activeOrders) {
      final label = _labelFor(order, planNames);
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
            ? 'Could not download the subscription for order ${order.id}.'
            : error.message;
        // The profile keeps whatever it had; the order is not dropped.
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
      orders: list.orders,
      stats: list.stats,
      managed: managed,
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

  /// The label priority the ticket specifies.
  String _labelFor(LoxOrder order, Map<int, String> planNames) {
    if (order.comment.isNotEmpty) return order.comment;
    if (order.planId case final planId?) {
      if (planNames[planId] case final planName? when planName.isNotEmpty) {
        return '$planName (#${order.id})';
      }
    }
    return 'LoxCloud #${order.id}';
  }

  Future<LoxProfileDraft> _draftFor(
    LoxOrder order,
    String label,
    LoxManagedProfile? existing,
  ) async {
    final detail = await _client.unary(
      _orderService,
      'GetProxyOrder',
      body: {'orderId': order.id},
      accessToken: _token,
    );
    final subInfo = protoMessage(detail['subInfo']);
    final clash = protoString(subInfo['clash']);
    if (clash == null || clash.isEmpty) {
      throw const LoxRpcException(
        connectCode: LoxConnectCode.notFound,
        message: 'The order has no Clash subscription.',
      );
    }
    final url = Uri.parse(clash);
    final subscription = await _fetcher.fetch(url);
    return LoxProfileDraft(
      orderId: order.id,
      label: label,
      url: url,
      subscription: subscription,
      profileId: existing?.profileId,
    );
  }

  /// `planId -> plan.name`, best effort: a failure here only costs a nicer
  /// label, so it never fails the sync.
  Future<Map<int, String>> _planNames() async {
    try {
      final body = await _client.unary(
        _orderService,
        'GetProxyPlans',
        accessToken: _token,
      );
      final names = <int, String>{};
      for (final item in protoList(body['plans'])) {
        final plan = protoMessage(item);
        final id = protoInt64(plan['id']);
        final name = protoString(plan['name']);
        if (id != null && name != null && name.isNotEmpty) {
          names[id] = name;
        }
      }
      return names;
    } on LoxRpcException {
      return const {};
    }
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
