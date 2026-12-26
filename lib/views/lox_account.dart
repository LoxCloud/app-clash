import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_news.dart';

/// The LoxCloud account page: sign in, TOTP, the account itself, and where the
/// API it talks to is configured.
///
/// It reads as one page rather than a wizard: the login form, the TOTP step and
/// the signed-in summary are all sections of the same scroll view, so switching
/// between them does not push and pop routes.
class LoxAccountView extends ConsumerStatefulWidget {
  const LoxAccountView({super.key});

  @override
  ConsumerState<LoxAccountView> createState() => _LoxAccountViewState();
}

class _LoxAccountViewState extends ConsumerState<LoxAccountView> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _apiUrl = TextEditingController();

  var _needsCode = false;
  var _busy = false;
  String? _error;
  String? _notice;
  var _apiUrlLoaded = false;

  @override
  void initState() {
    super.initState();
    // Load a stored session the first time the page is opened. It reads the
    // keystore and runs GetMe, so the account section has something to show
    // instead of staying on "Loading".
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final repository = ref.read(loxAuthRepositoryProvider);
    setState(() => _busy = true);
    try {
      final user = await repository.restore();
      if (user != null) _syncOrders();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Pulls the account's orders, once, after a session starts.
  ///
  /// Without this the page shows the empty state until the user finds "Refresh
  /// plans", which reads as "you have no plan" to someone who has one. The
  /// controller ignores a call while a sync is already running, so login and
  /// restore can both ask without stacking requests.
  void _syncOrders() {
    unawaited(ref.read(loxOrderStateProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _apiUrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    final repository = ref.read(loxAuthRepositoryProvider);
    try {
      final result = await repository.login(
        email: _email.text,
        password: _password.text,
        mfaCode: _needsCode ? _code.text : null,
      );
      if (!mounted) return;
      switch (result) {
        case LoxLoginSuccess():
          _code.clear();
          setState(() {
            _needsCode = false;
            _error = null;
          });
          _syncOrders();
        case LoxLoginNeedsTwoFactor():
          setState(() {
            _needsCode = true;
            _notice = 'Enter the 6-digit code from your authenticator app.';
          });
        case LoxLoginFailed(:final failure, :final message):
          setState(() {
            _error = _failureText(failure, message);
            // A wrong code keeps the TOTP step open for another try.
            if (failure != LoxAuthFailure.invalidTwoFactorCode) {
              _needsCode = false;
            }
          });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _failureText(LoxAuthFailure failure, String message) {
    return switch (failure) {
      LoxAuthFailure.badCredentials => 'Email or password is incorrect.',
      LoxAuthFailure.invalidTwoFactorCode => 'That code was not accepted.',
      LoxAuthFailure.twoFactorRequired => 'A verification code is required.',
      LoxAuthFailure.rateLimited =>
        'Too many attempts. Wait a minute and try again.',
      LoxAuthFailure.unavailable =>
        message.isEmpty ? 'Could not reach the server.' : message,
    };
  }

  Future<void> _logout() async {
    setState(() => _busy = true);
    try {
      await ref.read(loxAuthRepositoryProvider).logout();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _needsCode = false;
          _password.clear();
          _code.clear();
        });
      }
    }
  }

  Future<void> _saveApiUrl() async {
    final accepted = await ref
        .read(loxApiBaseUrlProvider.notifier)
        .set(_apiUrl.text);
    if (!mounted) return;
    setState(() {
      _error = accepted ? null : 'That is not an http(s) address.';
      _notice = accepted ? 'API address saved.' : null;
    });
    if (accepted) {
      _apiUrl.text = ref.read(loxApiBaseUrlProvider).toString();
    }
  }

  Future<void> _resetApiUrl() async {
    await ref.read(loxApiBaseUrlProvider.notifier).set(null);
    if (!mounted) return;
    setState(() {
      _apiUrl.text = ref.read(loxApiBaseUrlProvider).toString();
      _error = null;
      _notice = 'API address reset to the default.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(loxAuthStateProvider).value;
    final repository = ref.watch(loxAuthRepositoryProvider);
    final loggedIn = auth?.isLoggedIn ?? repository.isLoggedIn;
    final user = auth?.user ?? repository.user;
    return BaseScaffold(
      title: 'LoxCloud',
      body: SectionsView(
        children: [
          // Above the login form: a maintenance notice has to reach someone
          // who cannot sign in, which is what `accessOptionalUser` allows.
          const LoxNewsView(),
          if (loggedIn && user != null) ...[
            _buildAccount(context, user),
            _buildOrders(context),
          ] else if (loggedIn)
            _buildLoadingAccount(context)
          else
            _buildLogin(context),
          _buildApiSection(context),
        ],
      ),
    );
  }

  Widget _buildLogin(BuildContext context) {
    return generateSection(
      title: 'Sign in',
      items: [
        ListItem(
          title: TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enabled: !_busy,
            decoration: const InputDecoration(hintText: 'Email'),
          ),
        ),
        ListItem(
          title: TextField(
            controller: _password,
            obscureText: true,
            enabled: !_busy,
            decoration: const InputDecoration(hintText: 'Password'),
            onSubmitted: (_) => unawaited(_submit()),
          ),
        ),
        if (_needsCode)
          ListItem(
            title: TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              enabled: !_busy,
              decoration: const InputDecoration(hintText: '6-digit code'),
              onSubmitted: (_) => unawaited(_submit()),
            ),
          ),
        if (_error case final error?)
          ListItem(title: Text(error), subtitle: const Text('')),
        if (_notice case final notice?) ListItem(title: Text(notice)),
        ListItem(
          title: Text(
            _busy
                ? 'Working…'
                : _needsCode
                ? 'Verify'
                : 'Sign in',
          ),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onTap: _busy ? null : () => unawaited(_submit()),
        ),
      ],
    );
  }

  Widget _buildLoadingAccount(BuildContext context) {
    // `loggedIn && user == null` means the session exists but `GetMe` did not
    // come back — a network blip, or a token the backend refused. Left as a
    // spinner the page would be a dead end, so it offers both ways out.
    return generateSection(
      title: 'Account',
      items: [
        ListItem(
          title: Text(
            _busy ? 'Loading your account…' : 'Could not load your account',
          ),
          subtitle: _busy
              ? null
              : const Text('Check your connection and try again.'),
        ),
        if (!_busy)
          ListItem(
            title: const Text('Try again'),
            onTap: () => unawaited(_reloadAccount()),
          ),
        if (!_busy)
          ListItem(
            title: const Text('Sign out'),
            trailing: const GlyphIcon(AppGlyphs.openExternal),
            onTap: () => unawaited(_logout()),
          ),
      ],
    );
  }

  /// Re-runs `GetMe` for a session that is already in place.
  Future<void> _reloadAccount() async {
    setState(() => _busy = true);
    try {
      final user = await ref.read(loxAuthRepositoryProvider).loadUser();
      // A successful retry means the session works again, so the plans can be
      // fetched too — otherwise the page would show the account but still the
      // empty order state.
      if (user != null) _syncOrders();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildAccount(BuildContext context, LoxUser user) {
    return generateSection(
      title: 'Account',
      items: [
        ListItem(title: Text(user.displayName), subtitle: Text(user.email)),
        if (user.money case final money?)
          ListItem(title: const Text('Balance'), subtitle: Text('$money')),
        ListItem(
          title: const Text('Two-factor authentication'),
          subtitle: Text(user.is2faEnabled ? 'On' : 'Off'),
        ),
        ListItem(
          title: const Text('Email verified'),
          subtitle: Text(user.isEmailVerify ? 'Yes' : 'No'),
        ),
        ListItem(
          title: const Text('Sign out'),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onTap: _busy ? null : () => unawaited(_logout()),
        ),
      ],
    );
  }

  /// The plans this account has, and the way out to the web panel.
  ///
  /// An account with no order gets the "buy a plan" link; one whose plans are
  /// all over gets "renew"; one with a live plan gets the plan's own row plus a
  /// refresh.
  Widget _buildOrders(BuildContext context) {
    final state = ref.watch(loxOrderStateProvider);
    final web = ref.watch(loxWebBaseUrlProvider);
    final controller = ref.read(loxOrderStateProvider.notifier);
    void open(LoxWebPage page) => dialogs.openUrl(page.resolve(web).toString());

    final items = <Widget>[];
    if (state.error case final error?) {
      items.add(ListItem(title: Text(error)));
    }
    for (final order in state.activeOrders) {
      final managed = state.managed
          .where((entry) => entry.orderId == order.id)
          .firstOrNull;
      items.add(
        ListItem(
          title: Text(managed?.label ?? 'LoxCloud #${order.id}'),
          subtitle: Text(
            order.expireTime == null
                ? 'Active'
                : 'Active until ${_date(order.expireTime!)}',
          ),
          trailing: const GlyphIcon(AppGlyphs.arrowUp),
          onTap: () => open(LoxWebPage.orders),
        ),
      );
    }
    for (final order in state.inactiveOrders) {
      items.add(
        ListItem(
          title: Text('Order #${order.id}'),
          subtitle: Text(order.status.label),
          onTap: () => open(LoxWebPage.orders),
        ),
      );
    }
    if (state.isEmpty) {
      items.add(
        ListItem(
          title: const Text('No plan yet'),
          subtitle: const Text('Get a plan on the LoxCloud panel.'),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onTap: () => open(LoxWebPage.dashboard),
        ),
      );
    } else if (state.hasOnlyInactive) {
      items.add(
        ListItem(
          title: const Text('Renew your plan'),
          subtitle: const Text('Your plans have expired.'),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onTap: () => open(LoxWebPage.orders),
        ),
      );
    }
    items.add(
      ListItem(
        title: Text(state.syncing ? 'Refreshing…' : 'Refresh plans'),
        onTap: state.syncing ? null : () => unawaited(controller.refresh()),
      ),
    );
    items.add(
      ListItem(
        title: const Text('Top up / buy a plan'),
        trailing: const GlyphIcon(AppGlyphs.openExternal),
        onTap: () => open(LoxWebPage.dashboard),
      ),
    );
    items.add(
      ListItem(
        title: const Text('Support tickets'),
        trailing: const GlyphIcon(AppGlyphs.openExternal),
        onTap: () => open(LoxWebPage.tickets),
      ),
    );
    return generateSection(title: 'Plans', items: items);
  }

  static String _date(DateTime value) {
    final local = value.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  Widget _buildApiSection(BuildContext context) {
    if (!_apiUrlLoaded) {
      _apiUrlLoaded = true;
      _apiUrl.text = ref.read(loxApiBaseUrlProvider).toString();
    }
    final fallback = ref.watch(loxProxyFallbackProvider);
    return generateSection(
      title: 'Connection',
      items: [
        ListItem(
          title: TextField(
            controller: _apiUrl,
            autocorrect: false,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: defaultApiBaseUrl),
          ),
        ),
        ListItem(
          title: const Text('Save address'),
          onTap: () => unawaited(_saveApiUrl()),
        ),
        ListItem(
          title: const Text('Reset to default'),
          onTap: () => unawaited(_resetApiUrl()),
        ),
        ListItem.toggle(
          title: const Text('Fall back to the proxy'),
          subtitle: const Text(
            'When a direct connection to the API fails, retry through the '
            'running proxy. A server error is never retried this way.',
          ),
          value: fallback,
          onChanged: (value) =>
              ref.read(loxProxyFallbackProvider.notifier).set(value),
        ),
      ],
    );
  }
}
