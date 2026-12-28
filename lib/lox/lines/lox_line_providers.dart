import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/misc.dart' show Override;

abstract class _ProfileTable<T> extends Notifier<Map<int, T>> {
  late Future<void> _loaded;

  String get _key;
  Object? _encode(T value);
  T _decode(Object? value);

  @override
  Map<int, T> build() {
    _loaded = _load();
    return const {};
  }

  Future<void> _load() async {
    final Map<String, Object?> saved;
    try {
      saved = protoMessage(
        json.decode(await preferences.getLoxTable(_key) ?? '{}'),
      );
    } on FormatException {
      return;
    }
    if (!ref.mounted || saved.isEmpty) return;
    state = {
      for (final MapEntry(:key, :value) in saved.entries)
        ?int.tryParse(key): _decode(value),
    };
  }

  Future<void> _put(int profileId, T value) async {
    await _loaded;
    if (!ref.mounted) return;
    final kept = {for (final profile in ref.read(profilesProvider)) profile.id};
    state = {
      for (final entry in state.entries)
        if (kept.contains(entry.key)) entry.key: entry.value,
      profileId: value,
    };
    await preferences.setLoxTable(
      _key,
      json.encode({
        for (final entry in state.entries) '${entry.key}': _encode(entry.value),
      }),
    );
  }
}

class LoxLines extends _ProfileTable<Map<String, LoxLine>> {
  @override
  String get _key => loxLinesKey;

  @override
  Object? _encode(Map<String, LoxLine> value) => value;

  @override
  Map<String, LoxLine> _decode(Object? value) => {
    for (final MapEntry(:key, :value) in protoMessage(value).entries)
      key: ?LoxLine.fromJson(value),
  };

  Future<void> save(int profileId, Map<String, LoxLine> lines) async {
    await _loaded;
    if (!ref.mounted) return;
    if (const MapEquality<String, LoxLine>().equals(state[profileId], lines)) {
      return;
    }
    await _put(profileId, lines);
  }
}

final loxLinesProvider =
    NotifierProvider<LoxLines, Map<int, Map<String, LoxLine>>>(LoxLines.new);

class LoxFavoriteLines extends _ProfileTable<Set<String>> {
  @override
  String get _key => loxFavoriteLinesKey;

  @override
  Object? _encode(Set<String> value) => value.toList();

  @override
  Set<String> _decode(Object? value) => {
    for (final name in protoList(value)) ?protoString(name),
  };

  Future<void> toggle(String proxyName) async {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return;
    await _loaded;
    if (!ref.mounted) return;
    final names = {...?state[profileId]};
    if (!names.remove(proxyName)) names.add(proxyName);
    await _put(profileId, names);
  }
}

final loxFavoriteLinesProvider =
    NotifierProvider<LoxFavoriteLines, Map<int, Set<String>>>(
      LoxFavoriteLines.new,
    );

final loxCurrentLinesProvider = Provider<Map<String, LoxLine>>(
  (ref) =>
      ref.watch(loxLinesProvider)[ref.watch(currentProfileIdProvider)] ??
      const {},
);

final loxCurrentFavoritesProvider = Provider<Set<String>>(
  (ref) =>
      ref.watch(loxFavoriteLinesProvider)[ref.watch(
        currentProfileIdProvider,
      )] ??
      const {},
);

/// Shows the favorites, the lines of one region, or everything when neither is
/// set. The region is empty for lines whose region is not known.
typedef LoxLineFilter = ({bool favorites, String? region});

const loxEveryLine = (favorites: false, region: null);

class LoxLineFilterController extends Notifier<LoxLineFilter> {
  @override
  LoxLineFilter build() {
    ref.watch(currentProfileIdProvider);
    return loxEveryLine;
  }

  void show(LoxLineFilter filter) => state = filter;
}

final loxLineFilterProvider =
    NotifierProvider<LoxLineFilterController, LoxLineFilter>(
      LoxLineFilterController.new,
    );

final loxLineRegionsProvider = Provider<List<({String region, int count})>>((
  ref,
) {
  final counts = <String, int>{};
  for (final line in ref.watch(loxCurrentLinesProvider).values) {
    counts.update(line.region, (count) => count + 1, ifAbsent: () => 1);
  }
  return [
    for (final MapEntry(key: region, value: count) in counts.entries)
      (region: region, count: count),
  ]..sort((a, b) {
    if (a.region.isEmpty != b.region.isEmpty) return a.region.isEmpty ? 1 : -1;
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : a.region.compareTo(b.region);
  });
});

/// Null when nothing is hidden, also when a refresh took away the last line the
/// filter would show.
final _shownLinesProvider = Provider<Set<String>?>((ref) {
  final (:favorites, :region) = ref.watch(loxLineFilterProvider);
  if (!favorites && region == null) return null;
  final names = favorites
      ? ref.watch(loxCurrentFavoritesProvider)
      : {
          for (final MapEntry(key: name, value: line)
              in ref.watch(loxCurrentLinesProvider).entries)
            if (line.region == region) name,
        };
  return names.isEmpty ? null : names;
});

final List<Override> loxLineOverrides = [
  shownProxyNamesProvider.overrideWith((ref) => ref.watch(_shownLinesProvider)),
];
