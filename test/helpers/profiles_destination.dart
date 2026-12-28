import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';

/// Makes the profiles page the only home destination.
final profilesDestination = navigationItemsStateProvider.overrideWithValue(
  NavigationItemsState(
    value: [
      NavigationItem(
        glyph: AppGlyphs.profiles,
        label: PageLabel.profiles,
        builder: (_) => const ProfilesView(),
      ),
    ],
  ),
);
