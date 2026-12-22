import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'libraries_page.dart';
import 'settings_page.dart';

/// What the home screen shows, and which libraries there are to go to.
class HomeSettings extends StatelessWidget {
  const HomeSettings({super.key});

  /// 0 is for any time.
  static const _nextUpDays = [30, 90, 180, 365, 0];

  @override
  Widget build(BuildContext context) {
    final Session(:profile, :preferences) = SessionScope.of(context);
    return SettingsPage(
      title: t('home'),
      rows: [
        SettingRow(label: t('home_rows'), icon: AppIcons.look, onSelect: _openRows),
        SettingRow(
          label: t('libraries'),
          detail: () => t('libraries_detail'),
          icon: AppIcons.folder,
          onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const LibrariesPage())),
        ),
        SettingRow.choice(
          preferences.nextUpDays,
          label: t('next_up_days'),
          icon: AppIcons.next,
          choices: _nextUpDays,
          describe: (days) => days == 0 ? t('next_up_always') : t('next_up_within', {'time': plural('days', days)}),
        ),
        SettingRow.flag(preferences.isNextUpMerged, label: t('home_merged'), icon: AppIcons.collection),
        SettingRow.flag(preferences.isRewatching, label: t('next_up_rewatching'), icon: AppIcons.replay),
        if (profile.canChange) ...[
          SettingRow.flag(
            profile.configured('HidePlayedInLatest', initial: true),
            label: t('latest_hides_watched'),
            icon: AppIcons.watched,
          ),
          SettingRow(
            label: t('libraries_combine'),
            icon: AppIcons.collection,
            onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const _CombinePage())),
          ),
        ],
      ],
    );
  }

  void _openRows(BuildContext context) {
    final home = SessionScope.of(context).home;
    openSettings(
      context,
      title: t('home_rows'),
      rows: [
        for (final (index, slot) in home.slots.indexed)
          SettingRow(
            label: t('home_row', {'number': index + 1}),
            setting: slot,
            detail: () => _describe(Home.sectionAt(index, slot.value)),
            onSelect: (context) => unawaited(_choose(context, index)),
          ),
      ],
    );
  }

  Future<void> _choose(BuildContext context, int slot) async {
    final Session(:home, :profile) = SessionScope.of(context);
    final current = Home.sectionAt(slot, home.slots[slot].value);
    final chosen = await showOptions(
      context,
      title: t('home_row', {'number': slot + 1}),
      selected: current,
      options: [
        for (final section in HomeSection.values)
          if (section == current || !section.isLiveTv || (profile.policy?.enableLiveTvAccess ?? false))
            Option(value: section, label: _describe(section)),
      ],
    );
    if (chosen != null) {
      home.place(slot, chosen.value);
    }
  }

  static String _describe(HomeSection section) => switch (section) {
    HomeSection.libraries => t('home_row_tiles'),
    HomeSection.libraryButtons => t('home_row_buttons'),
    HomeSection.continueWatching => t('continue_watching'),
    HomeSection.continueListening => t('continue_listening'),
    HomeSection.continueReading => t('continue_reading'),
    HomeSection.onNow => t('on_now'),
    HomeSection.nextUp => t('next_up'),
    HomeSection.latest => t('home_row_latest'),
    HomeSection.recordings => t('recording_now'),
    HomeSection.none => t('home_row_none'),
  };
}

/// Makes one library of several with the same kind of thing in them.
class _CombinePage extends StatelessWidget {
  const _CombinePage();

  @override
  Widget build(BuildContext context) {
    final arrangement = SessionScope.of(context).arrangement;
    return SettingsPage.of(
      title: t('libraries_combine'),
      text: t('libraries_combine_text'),
      child: LoadView(
        load: arrangement.getFolders,
        builder: (context, folders) => folders.isEmpty
            ? Text(t('libraries_combine_none'), style: TextStyles.heading)
            : SettingList(
                rows: [
                  for (final folder in folders) SettingRow.flag(arrangement.isGrouped(folder), label: folder.name),
                ],
              ),
      ),
    );
  }
}
