import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the LoxCloud API is, and how the last request reached it.
class LoxConnectionView extends ConsumerStatefulWidget {
  const LoxConnectionView({super.key});

  @override
  ConsumerState<LoxConnectionView> createState() => _LoxConnectionViewState();
}

class _LoxConnectionViewState extends ConsumerState<LoxConnectionView> {
  late final _apiUrl = TextEditingController(
    text: ref.read(loxApiBaseUrlProvider).toString(),
  );
  String? _notice;

  @override
  void dispose() {
    _apiUrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = context.appLocalizations;
    final accepted = await ref
        .read(loxApiBaseUrlProvider.notifier)
        .set(_apiUrl.text);
    if (!mounted) return;
    setState(() {
      _notice = accepted ? l10n.loxAddressSaved : l10n.loxAddressInvalid;
    });
    if (accepted) _apiUrl.text = ref.read(loxApiBaseUrlProvider).toString();
  }

  Future<void> _reset() async {
    final l10n = context.appLocalizations;
    await ref.read(loxApiBaseUrlProvider.notifier).set(null);
    if (!mounted) return;
    _apiUrl.text = ref.read(loxApiBaseUrlProvider).toString();
    setState(() => _notice = l10n.loxAddressReset);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = ref.watch(loxProxyFallbackProvider);
    final status = ref.watch(loxConnectionStatusProvider);
    final l10n = context.appLocalizations;
    return Scaffold(
      title: l10n.loxApiAddress,
      body: SectionsView(
        children: [
          generateSection(
            items: [
              ListItem(
                title: TextField(
                  controller: _apiUrl,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    hintText: defaultApiBaseUrl,
                  ),
                ),
              ),
              ListItem(
                title: Text(l10n.loxAddressSource),
                subtitle: Text(_source(l10n)),
              ),
              if (_notice case final notice?) ListItem(title: Text(notice)),
              ListItem(
                title: Text(l10n.loxSaveAddress),
                onTap: () => unawaited(_save()),
              ),
              ListItem(
                title: Text(l10n.loxResetAddress),
                onTap: () => unawaited(_reset()),
              ),
            ],
          ),
          generateSection(
            items: [
              ListItem(
                title: Text(l10n.loxLastRequest),
                subtitle: Text(
                  _transportText(l10n, status, fallback: fallback),
                ),
              ),
              ListItem.toggle(
                title: Text(l10n.loxProxyFallback),
                subtitle: Text(
                  status.proxyRunning
                      ? l10n.loxProxyFallbackTip
                      : l10n.loxProxyFallbackIdleTip,
                ),
                value: fallback,
                onChanged: (value) =>
                    ref.read(loxProxyFallbackProvider.notifier).set(value),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _source(AppLocalizations l10n) {
    final live = ref.watch(loxApiBaseUrlProvider);
    if (ref.read(loxApiBaseUrlProvider.notifier).isSaved) {
      return l10n.loxApiSourceSaved;
    }
    if (live != resolveApiBaseUrl()) return l10n.loxApiSourceBackup;
    if (compiledApiBaseUrl != null) return l10n.loxApiSourceBuild;
    return l10n.loxApiSourceDefault;
  }

  String _transportText(
    AppLocalizations l10n,
    LoxConnectionStatus status, {
    required bool fallback,
  }) {
    return switch (status.lastTransport) {
      LoxTransport.direct => l10n.loxTransportDirect,
      LoxTransport.proxy => l10n.loxTransportProxy,
      null when !fallback => l10n.loxTransportPendingDirect,
      null when status.proxyRunning => l10n.loxTransportPendingFallback,
      null => l10n.loxTransportPendingNoProxy,
    };
  }
}
