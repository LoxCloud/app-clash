import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lox_rows.dart';

String _securityErrorText(LoxRpcException error) {
  final l10n = currentAppLocalizations;
  return switch (error.message) {
    'invalid old password' => l10n.loxWrongPassword,
    'invalid code' => l10n.loxBadCode,
    _ => loxErrorText(error),
  };
}

class LoxSecurityView extends ConsumerStatefulWidget {
  const LoxSecurityView({super.key});

  @override
  ConsumerState<LoxSecurityView> createState() => _LoxSecurityViewState();
}

class _LoxSecurityViewState extends ConsumerState<LoxSecurityView> {
  var _busy = false;
  String? _error;

  LoxSecurityActions get _actions => ref.read(loxSecurityActionsProvider);

  Future<void> _run(Future<void> Function() change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await change();
    } on LoxRpcException catch (failure) {
      error = _securityErrorText(failure);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _turnOn() => _run(() async {
    final setup = await _actions.startTwoFactor();
    if (!mounted) return;
    await showFormSheet<void>(
      context: context,
      builder: (_) => LoxTwoFactorForm(setup: setup),
    );
  });

  Future<void> _turnOff() async {
    final l10n = context.appLocalizations;
    final code = await dialogs.showCommonDialog<String>(
      child: InputDialog(
        title: l10n.loxTurnOffTwoFactor,
        value: '',
        labelText: l10n.loxCode,
        keyboardType: TextInputType.number,
      ),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    await _run(() => _actions.disableTwoFactor(code.trim()));
  }

  Future<void> _signOutOthers() async {
    final l10n = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: l10n.loxSignOutOthers,
      message: TextSpan(text: l10n.loxSignOutOthersConfirm),
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await _run(() async {
      final count = await _actions.signOutOthers();
      dialogs.showBanner(l10n.loxSignedOutOthers(count));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final twoFactor = ref.watch(loxAccountProvider).user?.is2faEnabled ?? false;
    return Scaffold(
      title: l10n.loxSecurity,
      body: SectionsView(
        children: [
          generateSection(
            items: [
              if (_error case final error?) LoxErrorRow(message: error),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.password),
                title: Text(l10n.loxChangePassword),
                onTap: () => unawaited(
                  showFormSheet<void>(
                    context: context,
                    builder: (_) => const LoxPasswordForm(),
                  ),
                ),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.lock),
                title: Text(
                  twoFactor
                      ? l10n.loxTurnOffTwoFactor
                      : l10n.loxTurnOnTwoFactor,
                ),
                subtitle: Text(twoFactor ? l10n.loxOn : l10n.loxOff),
                onTap: _busy
                    ? null
                    : () => unawaited(twoFactor ? _turnOff() : _turnOn()),
              ),
              ListItem(
                leading: const GlyphIcon(AppGlyphs.devices),
                title: Text(l10n.loxSignOutOthers),
                onTap: _busy ? null : () => unawaited(_signOutOthers()),
              ),
            ],
          ),
          const _RecentLogins(),
        ],
      ),
    );
  }
}

class _RecentLogins extends ConsumerWidget {
  const _RecentLogins();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final state = ref.watch(loxRecentLoginsProvider);
    return generateSection(
      title: l10n.loxRecentLogins,
      items: [
        if (state.error case final LoxRpcException error)
          LoxErrorRow(
            message: loxErrorText(error),
            onRetry: () => ref.invalidate(loxRecentLoginsProvider),
          )
        else if (state.value case final logins?)
          if (logins.isEmpty)
            ListItem(title: Text(l10n.noData))
          else
            for (final login in logins)
              ListItem(
                title: Text(
                  login.device.isEmpty ? l10n.loxUnknownDevice : login.device,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    if (login.place.isNotEmpty) login.place,
                    ?login.time?.showFull,
                  ].join(' · '),
                ),
              )
        else
          ListItem(title: Text(l10n.loading)),
      ],
    );
  }
}

class LoxPasswordForm extends ConsumerStatefulWidget {
  const LoxPasswordForm({super.key});

  @override
  ConsumerState<LoxPasswordForm> createState() => _LoxPasswordFormState();
}

class _LoxPasswordFormState extends ConsumerState<LoxPasswordForm> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  String? _issue() {
    final l10n = context.appLocalizations;
    if (_current.text.isEmpty) return l10n.emptyTip(l10n.loxCurrentPassword);
    if (_next.text.length < loxMinPasswordLength) {
      return l10n.loxPasswordTooShort(loxMinPasswordLength);
    }
    return _next.text == _again.text ? null : l10n.loxPasswordMismatch;
  }

  Future<void> _submit() async {
    final l10n = context.appLocalizations;
    final issue = _issue();
    setState(() {
      _error = issue;
      _saving = issue == null;
    });
    if (issue != null) return;
    try {
      await ref
          .read(loxSecurityActionsProvider)
          .changePassword(current: _current.text, next: _next.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      dialogs.showBanner(l10n.loxPasswordChanged);
    } on LoxRpcException catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error.isOutcomeUnknown
            ? l10n.loxPasswordUnconfirmed
            : _securityErrorText(error),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return FormPage(
      title: l10n.loxChangePassword,
      onSave: () => unawaited(_submit()),
      saving: _saving,
      error: _error,
      children: [
        generateSection(
          items: [
            for (final (title, controller) in [
              (l10n.loxCurrentPassword, _current),
              (l10n.loxNewPassword, _next),
              (l10n.loxRepeatPassword, _again),
            ])
              FormRow(
                title: title,
                trailing: FormRowSecretTextField(
                  controller: controller,
                  hintText: l10n.required,
                ),
              ),
          ],
          footer: l10n.loxPasswordTip,
          last: true,
        ),
      ],
    );
  }
}

class LoxTwoFactorForm extends ConsumerStatefulWidget {
  const LoxTwoFactorForm({super.key, required this.setup});

  final LoxTwoFactorSetup setup;

  @override
  ConsumerState<LoxTwoFactorForm> createState() => _LoxTwoFactorFormState();
}

class _LoxTwoFactorFormState extends ConsumerState<LoxTwoFactorForm> {
  final _code = TextEditingController();
  var _saving = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.appLocalizations;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = l10n.loxCodeRequired);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(loxSecurityActionsProvider).confirmTwoFactor(code);
      if (!mounted) return;
      Navigator.of(context).pop();
      dialogs.showBanner(l10n.loxTwoFactorOn);
    } on LoxRpcException catch (error) {
      if (mounted) setState(() => _error = _securityErrorText(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final LoxTwoFactorSetup(:secret, :url, :backupCodes) = widget.setup;
    return FormPage(
      title: l10n.loxTurnOnTwoFactor,
      saveLabel: l10n.loxVerify,
      onSave: () => unawaited(_submit()),
      saving: _saving,
      error: _error,
      children: [
        generateSection(
          items: [
            if (QrCodeView.fits(url))
              DecorationListItem(
                title: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(child: QrCodeView(data: url)),
                ),
              ),
            ListItem(
              title: Text(l10n.loxTwoFactorKey),
              subtitle: Text(secret),
              trailing: const GlyphIcon(AppGlyphs.copy),
              onTap: () => unawaited(dialogs.copy(secret)),
            ),
          ],
          footer: l10n.loxTwoFactorTip,
        ),
        if (backupCodes.isNotEmpty)
          generateSection(
            title: l10n.loxBackupCodes,
            items: [
              ListItem(
                title: Text(backupCodes.join('\n')),
                trailing: const GlyphIcon(AppGlyphs.copy),
                onTap: () => unawaited(dialogs.copy(backupCodes.join('\n'))),
              ),
            ],
            footer: l10n.loxBackupCodesTip,
          ),
        generateSection(
          items: [
            FormRow(
              title: l10n.loxCode,
              trailing: FormRowTextField(
                controller: _code,
                hintText: l10n.required,
                keyboardType: TextInputType.number,
                onFieldSubmitted: (_) => unawaited(_submit()),
              ),
            ),
          ],
          last: true,
        ),
      ],
    );
  }
}
