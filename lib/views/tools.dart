import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'config/dns.dart';
import 'config/mitm.dart';
import 'config/network.dart';
import 'config/tailscale.dart';
import 'developer.dart';
import 'lox_connection.dart';

class ToolsView extends ConsumerStatefulWidget {
  const ToolsView({super.key});

  @override
  ConsumerState<ToolsView> createState() => _ToolViewState();
}

class _ToolViewState extends ConsumerState<ToolsView> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildNavigationMenuItem(NavigationItem navigationItem) {
    return ListItem.open(
      leading: GlyphIcon(navigationItem.glyph),
      title: Text(navigationItem.label.label),
      builder: navigationItem.builder,
      forceFull: navigationItem.modes.contains(NavigationItemMode.moreFull),
    );
  }

  Widget _getCoreList() {
    return generateSection(
      title: context.appLocalizations.coreGroup,
      items: [
        const _NetworkItem(),
        const _DnsItem(),
        if (system.isAndroid) const _AccessItem(),
        const TailscaleEntry(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final developerMode = ref.watch(
      appSettingProvider.select((state) => state.developerMode),
    );
    final navigation = ref
        .watch(moreToolsSelectorStateProvider)
        .navigationItems;
    final items = [
      if (navigation.isNotEmpty)
        generateSection(items: navigation.map(_buildNavigationMenuItem)),
      _getCoreList(),
      const MitmSection(),
      generateSection(
        items: [
          const _ApiAddressItem(),
          if (developerMode) const _DeveloperItem(),
        ],
      ),
    ];
    return Scaffold(
      title: context.appLocalizations.advancedSettings,
      isLoading: ref.watch(loadingProvider(LoadingTag.mitm)),
      body: Builder(
        builder: (context) => SectionsView.builder(
          key: toolsStoreKey,
          controller: _controller,
          itemCount: items.length,
          itemBuilder: (_, index) => items[index],
          bottom: 20,
        ),
      ),
    );
  }
}

class _AccessItem extends StatelessWidget {
  const _AccessItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: Text(context.appLocalizations.accessControl),
      widget: const AccessView(),
    );
  }
}

class _NetworkItem extends StatelessWidget {
  const _NetworkItem();

  @override
  Widget build(BuildContext context) {
    final title = context.appLocalizations.network;
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.key),
      title: Text(title),
      widget: BaseScaffold(title: title, body: const NetworkListView()),
    );
  }
}

class _DnsItem extends StatelessWidget {
  const _DnsItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.dns),
      title: const Text('DNS'),
      widget: const DnsView(),
    );
  }
}

class _ApiAddressItem extends StatelessWidget {
  const _ApiAddressItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.link),
      title: Text(context.appLocalizations.loxApiAddress),
      widget: const LoxConnectionView(),
    );
  }
}

class _DeveloperItem extends StatelessWidget {
  const _DeveloperItem();

  @override
  Widget build(BuildContext context) {
    return ListItem.open(
      leading: const GlyphIcon(AppGlyphs.cpu),
      title: Text(context.appLocalizations.developerMode),
      widget: const DeveloperView(),
    );
  }
}
