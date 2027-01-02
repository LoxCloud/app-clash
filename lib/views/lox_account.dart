import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_settings.dart';
import 'lox_diagnostics.dart';
import 'lox_messages.dart';
import 'lox_news.dart';
import 'lox_security.dart';
import 'lox_tickets.dart';
import 'lox_top_up.dart';

/// The account tab: signing in, the account itself and the app's settings.
class LoxAccountView extends ConsumerStatefulWidget {
  const LoxAccountView({super.key});

  @override
  ConsumerState<LoxAccountView> createState() => _LoxAccountViewState();
}

class _LoxAccountViewState extends ConsumerState<LoxAccountView> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();

  var _needsCode = false;
  var _busy = false;
  String? _error;
  String? _notice;

  void _syncOrders() {
    unawaited(ref.read(loxOrderStateProvider.notifier).refresh());
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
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
            _notice = context.appLocalizations.loxEnterCode;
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
    final l10n = context.appLocalizations;
    return switch (failure) {
      LoxAuthFailure.badCredentials => l10n.loxBadCredentials,
      LoxAuthFailure.invalidTwoFactorCode => l10n.loxBadCode,
      LoxAuthFailure.twoFactorRequired => l10n.loxCodeRequired,
      LoxAuthFailure.rateLimited => l10n.loxRateLimited,
      LoxAuthFailure.unavailable =>
        message.isEmpty ? l10n.loxNewsUnreachable : message,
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

  @override
  Widget build(BuildContext context) {
    final restoring = ref.watch(loxSessionRestoreProvider).isLoading;
    final (:loggedIn, :user) = ref.watch(loxAccountProvider);
    return Scaffold(
      title: PageLabel.account.label,
      body: SectionsView(
        children: [
          // Someone who cannot sign in still has to see a maintenance notice.
          const LoxNewsView(),
          if (loggedIn && user != null)
            _buildAccount(context, user)
          else if (loggedIn || restoring)
            _buildLoadingAccount(context, loading: _busy || restoring)
          else
            _buildLogin(context),
          const _SupportSection(),
          const AppSettingsSection(),
          const AppInfoSection(),
        ],
      ),
    );
  }

  Widget _buildLogin(BuildContext context) {
    final l10n = context.appLocalizations;
    return generateSection(
      title: l10n.loxSignIn,
      items: [
        ListItem(
          title: TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            enabled: !_busy,
            decoration: InputDecoration(hintText: l10n.loxEmail),
          ),
        ),
        ListItem(
          title: TextField(
            controller: _password,
            obscureText: true,
            enabled: !_busy,
            decoration: InputDecoration(hintText: l10n.loxPassword),
            onSubmitted: (_) => unawaited(_submit()),
          ),
        ),
        if (_needsCode)
          ListItem(
            title: TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              enabled: !_busy,
              decoration: InputDecoration(hintText: l10n.loxCode),
              onSubmitted: (_) => unawaited(_submit()),
            ),
          ),
        if (_error case final error?) ListItem(title: Text(error)),
        if (_notice case final notice?) ListItem(title: Text(notice)),
        ListItem(
          title: Text(
            _busy
                ? l10n.loxWorking
                : _needsCode
                ? l10n.loxVerify
                : l10n.loxSignIn,
          ),
          onTap: _busy ? null : () => unawaited(_submit()),
        ),
      ],
    );
  }

  Widget _buildLoadingAccount(BuildContext context, {required bool loading}) {
    final l10n = context.appLocalizations;
    // `loggedIn && user == null` means the session exists but `GetMe` did not
    // come back — a network blip, or a token the backend refused. Left as a
    // spinner the page would be a dead end, so it offers both ways out.
    return generateSection(
      title: l10n.account,
      items: [
        ListItem(
          title: Text(loading ? l10n.loxLoadingAccount : l10n.loxAccountFailed),
          subtitle: loading ? null : Text(l10n.loxAccountFailedTip),
        ),
        if (!loading)
          ListItem(
            title: Text(l10n.loxTryAgain),
            onTap: () => unawaited(_reloadAccount()),
          ),
        if (!loading)
          ListItem(
            title: Text(l10n.loxSignOut),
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
    final l10n = context.appLocalizations;
    return generateSection(
      title: l10n.account,
      items: [
        ListItem(title: Text(user.displayName), subtitle: Text(user.email)),
        const _MessagesItem(),
        if (user.money case final money?)
          if (ref.watch(loxConfigProvider).allows('payment'))
            ListItem.open(
              title: Text(l10n.loxBalance),
              subtitle: Text(loxMoney(money)),
              builder: (_) => const LoxTopUpView(),
            )
          else
            ListItem(
              title: Text(l10n.loxBalance),
              subtitle: Text(loxMoney(money)),
            ),
        ListItem.open(
          title: Text(l10n.loxSecurity),
          subtitle: Text(
            '${l10n.loxTwoFactor} · '
            '${user.is2faEnabled ? l10n.loxOn : l10n.loxOff}',
          ),
          builder: (_) => const LoxSecurityView(),
        ),
        ListItem(
          title: Text(l10n.loxEmailVerified),
          subtitle: Text(user.isEmailVerify ? l10n.loxYes : l10n.loxNo),
        ),
        ListItem(
          title: Text(l10n.loxSignOut),
          onTap: _busy ? null : () => unawaited(_logout()),
        ),
      ],
    );
  }
}

class _MessagesItem extends ConsumerWidget {
  const _MessagesItem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final unread = ref.watch(
      loxOrderStateProvider.select((state) => state.unreadMessages),
    );
    return ListItem.open(
      title: Text(l10n.loxMessages),
      subtitle: Text(
        unread > 0 ? l10n.loxUnreadCount(unread) : l10n.loxNoUnread,
      ),
      builder: (_) => const LoxMessagesView(),
    );
  }
}

class _SupportSection extends ConsumerWidget {
  const _SupportSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final web = ref.watch(loxWebBaseUrlProvider);
    final loggedIn = ref.watch(loxAccountProvider).loggedIn;
    return generateSection(
      items: [
        if (ref.watch(loxConfigProvider).allows('ticket'))
          if (loggedIn)
            ListItem.open(
              leading: const GlyphIcon(AppGlyphs.compose),
              title: Text(l10n.loxSupportTickets),
              builder: (_) => const LoxTicketsView(),
            )
          else
            ListItem(
              leading: const GlyphIcon(AppGlyphs.compose),
              title: Text(l10n.loxSupportTickets),
              trailing: const GlyphIcon(AppGlyphs.openExternal),
              onTap: () =>
                  dialogs.openUrl(LoxWebPage.tickets.resolve(web).toString()),
            ),
        ListItem.open(
          leading: const GlyphIcon(AppGlyphs.radar),
          title: Text(l10n.loxDiagnostics),
          builder: (_) => const LoxDiagnosticsView(),
        ),
      ],
    );
  }
}
