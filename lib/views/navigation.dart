import 'dart:async';

import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:fl_clash/views/dashboard/widgets/lox_plan_strip.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/views.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart' show BaseNavigator;

class Navigation implements NavigationPort {
  static Navigation? _instance;

  @override
  List<NavigationItem> getItems({bool openLogs = false}) {
    return [
      NavigationItem(
        glyph: AppGlyphs.dashboard,
        label: PageLabel.dashboard,
        builder: (_) => const DashboardView(header: LoxPlanStrip()),
      ),
      NavigationItem(
        glyph: AppGlyphs.proxies,
        label: PageLabel.proxies,
        builder: (_) => const ProxiesView(),
      ),
      NavigationItem(
        glyph: AppGlyphs.layers,
        label: PageLabel.plans,
        builder: (_) => const LoxPlansView(),
      ),
      NavigationItem(
        glyph: AppGlyphs.account,
        label: PageLabel.account,
        builder: (_) => const LoxAccountView(),
      ),
      NavigationItem(
        glyph: AppGlyphs.profiles,
        label: PageLabel.profiles,
        builder: (_) => const ProfilesView(),
        modes: [NavigationItemMode.moreFull],
      ),
      NavigationItem(
        glyph: AppGlyphs.requests,
        label: PageLabel.requests,
        builder: (_) => const RequestsView(),
        modes: [NavigationItemMode.moreFull],
      ),
      NavigationItem(
        glyph: AppGlyphs.resources,
        label: PageLabel.resources,
        builder: (_) => const ResourcesView(),
        modes: [NavigationItemMode.more],
      ),
      NavigationItem(
        glyph: AppGlyphs.logs,
        label: PageLabel.logs,
        builder: (_) => const LogsView(),
        modes: openLogs ? [NavigationItemMode.moreFull] : [],
      ),
      NavigationItem(
        glyph: AppGlyphs.dataUsage,
        label: PageLabel.usage,
        builder: (_) => const UsageView(),
        modes: [NavigationItemMode.moreFull],
      ),
    ];
  }

  @override
  void showProfiles() {
    final root = globalState.navigatorKey.currentState;
    final open = ProfilesView.openContext;
    final route = open == null ? null : ModalRoute.of(open);
    final isOpen = route?.isActive ?? false;
    root?.popUntil((item) => item.isFirst || (isOpen && item == route));
    if (isOpen) {
      Navigator.of(open!).popUntil((item) => item == route);
      return;
    }
    // The account tab has no navigator to push on until it is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final host =
          const GlobalObjectKey(PageLabel.account).currentContext ??
          globalState.navigatorKey.currentContext;
      if (host == null || !host.mounted) return;
      unawaited(BaseNavigator.push(host, const ProfilesView()));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Future<void> editProfile(BuildContext context, Profile profile) =>
      showEditProfile(context, profile);

  Navigation._internal();

  factory Navigation() {
    _instance ??= Navigation._internal();
    return _instance!;
  }
}

final navigation = Navigation();
