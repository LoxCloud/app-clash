import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

String loxRegionName(AppLocalizations l10n, String code) => switch (code) {
  'HK' => l10n.regionHK,
  'TW' => l10n.regionTW,
  'CN' => l10n.regionCN,
  'JP' => l10n.regionJP,
  'KR' => l10n.regionKR,
  'SG' => l10n.regionSG,
  'US' => l10n.regionUS,
  'CA' => l10n.regionCA,
  'GB' => l10n.regionGB,
  'FR' => l10n.regionFR,
  'DE' => l10n.regionDE,
  'NL' => l10n.regionNL,
  'RU' => l10n.regionRU,
  'TR' => l10n.regionTR,
  'AU' => l10n.regionAU,
  'IN' => l10n.regionIN,
  'BR' => l10n.regionBR,
  '' => l10n.other,
  _ => code,
};

/// Null while there is neither a region to choose nor a favorite to show.
IconButtonData? loxLineFilterAction(BuildContext context, WidgetRef ref) {
  final l10n = context.appLocalizations;
  final regions = ref.watch(loxLineRegionsProvider);
  final favorites = ref.watch(loxCurrentFavoritesProvider);
  final filter = ref.watch(loxLineFilterProvider);
  if (regions.length < 2 && favorites.isEmpty && filter == loxEveryLine) {
    return null;
  }
  PopupMenuItem item(
    String label,
    LoxLineFilter value, {
    PopupMenuSection? section,
  }) => PopupMenuItem(
    label: label,
    checked: filter == value,
    section: section,
    onPressed: () => ref.read(loxLineFilterProvider.notifier).show(value),
  );
  return IconButtonData(
    glyph: AppGlyphs.filter,
    tooltip: l10n.loxFilterLines,
    isSelected: ref.watch(shownProxyNamesProvider) != null,
    onPressed: null,
    menuItems: () => [
      item(l10n.loxAllLines, loxEveryLine),
      if (favorites.isNotEmpty || filter.favorites)
        item('${l10n.loxFavorites} (${favorites.length})', (
          favorites: true,
          region: null,
        )),
      for (final (index, (:region, :count)) in regions.indexed)
        item('${loxRegionName(l10n, region)} ($count)', (
          favorites: false,
          region: region,
        ), section: index == 0 ? const PopupMenuSection() : null),
    ],
  );
}

String loxLineLabel(AppLocalizations l10n, LoxLine? line, String type) => [
  if (line != null && line.region.isNotEmpty) loxRegionName(l10n, line.region),
  if (line != null) line.rateLabel,
  if (line?.isRelay ?? false) l10n.loxRelay,
  type,
].join(' · ');

PopupMenuItem loxFavoriteMenuItem(
  BuildContext context,
  WidgetRef ref,
  String proxyName, {
  required bool favorite,
}) => PopupMenuItem(
  glyph: AppGlyphs.star,
  label: context.appLocalizations.loxFavorite,
  checked: favorite,
  onPressed: () =>
      unawaited(ref.read(loxFavoriteLinesProvider.notifier).toggle(proxyName)),
);
