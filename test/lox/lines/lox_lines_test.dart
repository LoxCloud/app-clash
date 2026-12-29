import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/lox/lox.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_profiles.dart';

const _lines = {
  'HK 1': LoxLine(region: 'HK'),
  'HK 2': LoxLine(region: 'HK', rate: 0.5, isRelay: true),
  'JP 1': LoxLine(region: 'JP', rate: 2),
  'X 1': LoxLine(),
};

final _groups = [
  Group(
    name: 'Proxy',
    type: GroupType.Selector,
    all: [
      const Proxy(name: 'Auto', type: 'URLTest'),
      for (final name in _lines.keys) Proxy(name: name, type: 'Vmess'),
    ],
  ),
  const Group(
    name: 'Direct',
    type: GroupType.Selector,
    all: [Proxy(name: 'DIRECT', type: 'Direct')],
  ),
];

void main() {
  final first = Profile.normal().copyWith(id: 1);
  final second = Profile.normal().copyWith(id: 2);

  Future<void> clearPreferences() {
    SharedPreferences.setMockInitialValues({});
    return preferences.rebind();
  }

  setUp(clearPreferences);
  tearDown(clearPreferences);

  ProviderContainer open({List<Profile>? profiles}) {
    final container = ProviderContainer(
      overrides: [
        ...loxLineOverrides,
        profilesProvider.overrideWith(
          () => TestProfiles(profiles ?? [first, second]),
        ),
        currentProfileIdProvider.overrideWithBuild((_, _) => 1),
        groupsProvider.overrideWithValue(_groups),
        currentGroupsStateProvider.overrideWithValue(
          GroupsState(value: _groups),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<ProviderContainer> withLines() async {
    final container = open();
    await container.read(loxLinesProvider.notifier).save(1, _lines);
    return container;
  }

  Map<String, List<String>> shown(ProviderContainer container) => {
    for (final group in container.read(proxiesListStateProvider).groups)
      group.name: [for (final proxy in group.all) proxy.name],
  };

  test('reads what the backend says about each proxy', () {
    final lines = LoxLine.fromNodeMeta([
      {
        'proxyName': 'HK 2',
        'regionCode': 'HK',
        'trafficRate': 0.5,
        'isRelay': true,
      },
      {'proxyName': 'Free'},
      {'regionCode': 'JP'},
    ]);

    expect(lines.keys, ['HK 2', 'Free']);
    expect(lines['HK 2'], _lines['HK 2']);
    expect(lines['HK 2']!.rateLabel, '0.5x');
    expect(lines['Free']!.rateLabel, '0x');
    expect(_lines['JP 1']!.rateLabel, '2x');
  });

  test('lines and favorites are there on the next launch', () async {
    final container = await withLines();
    await container.read(loxFavoriteLinesProvider.notifier).toggle('JP 1');

    final next = open()
      ..read(loxLinesProvider)
      ..read(loxFavoriteLinesProvider);
    await pumpEventQueue();

    expect(next.read(loxCurrentLinesProvider), _lines);
    expect(next.read(loxCurrentFavoritesProvider), {'JP 1'});
  });

  test('the lines of a deleted profile go with the next refresh', () async {
    final container = await withLines();
    await container.read(loxLinesProvider.notifier).save(2, _lines);

    final next = open(profiles: [second]);
    await next.read(loxLinesProvider.notifier).save(2, const {
      'JP 1': LoxLine(region: 'JP'),
    });

    expect(next.read(loxLinesProvider).keys, [2]);
  });

  test('lists regions by size, the unknown last', () async {
    final container = await withLines();

    expect(container.read(loxLineRegionsProvider), [
      (region: 'HK', count: 2),
      (region: 'JP', count: 1),
      (region: '', count: 1),
    ]);
  });

  test('a region narrows the groups to its lines', () async {
    final container = await withLines();
    expect(shown(container).keys, ['Proxy', 'Direct']);

    container.read(loxLineFilterProvider.notifier).show((
      favorites: false,
      region: 'HK',
    ));

    expect(shown(container), {
      'Proxy': ['HK 1', 'HK 2'],
    });
  });

  test('favorites can be shown alone, until there are none', () async {
    final container = await withLines();
    final favorites = container.read(loxFavoriteLinesProvider.notifier);
    await favorites.toggle('JP 1');
    container.read(loxLineFilterProvider.notifier).show((
      favorites: true,
      region: null,
    ));
    expect(shown(container), {
      'Proxy': ['JP 1'],
    });

    await favorites.toggle('JP 1');
    expect(shown(container).keys, ['Proxy', 'Direct']);
  });

  test('a refresh that drops the region shows everything again', () async {
    final container = await withLines();
    container.read(loxLineFilterProvider.notifier).show((
      favorites: false,
      region: 'JP',
    ));
    await container.read(loxLinesProvider.notifier).save(1, const {
      'HK 1': LoxLine(region: 'HK'),
    });

    expect(shown(container).keys, ['Proxy', 'Direct']);
  });

  test('switching profiles clears the filter', () async {
    final container = await withLines();
    container.read(loxLineFilterProvider.notifier).show((
      favorites: false,
      region: 'HK',
    ));
    container.read(currentProfileIdProvider.notifier).value = 2;

    expect(container.read(loxLineFilterProvider), loxEveryLine);
    expect(container.read(loxCurrentLinesProvider), isEmpty);
  });
}
