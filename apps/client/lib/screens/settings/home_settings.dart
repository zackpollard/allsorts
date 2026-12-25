import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/quiet_panel.dart';
import '../../components/row_list.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../home_shell.dart';
import '../libraries_view.dart';
import 'libraries_page.dart';
import 'settings_page.dart';

/// What the home screen shows, and which libraries there are to go to.
class HomeSettings extends StatelessWidget {
  const HomeSettings({super.key});

  /// 0 is for any time.
  static const _nextUpDays = [30, 90, 180, 365, 0];

  @override
  Widget build(BuildContext context) {
    final Session(:home, :profile, :preferences) = SessionScope.of(context);
    final views = home.keptViews ?? const [];
    return SettingsPage(
      title: t('home'),
      rows: [
        SettingRow(
          label: t('home_rows'),
          icon: AppIcons.look,
          onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const _RowsPage())),
        ),
        SettingRow(
          label: t('libraries'),
          detail: () => t('libraries_detail'),
          icon: AppIcons.folder,
          onSelect: (context) => Navigator.of(context).push(screenRoute<void>(const LibrariesPage())),
        ),
        if (HomeShell.hasBar(context) && views.isNotEmpty)
          SettingRow(
            label: t('bar_library'),
            icon: AppIcons.libraries,
            setting: preferences.thirdPlace,
            detail: () => home.thirdPlaceIn(views)?.name ?? '',
            onSelect: (context) => unawaited(chooseThirdPlace(context, views)),
          ),
        SettingRow.choice(
          preferences.nextUpDays,
          label: t('next_up_days'),
          icon: AppIcons.next,
          choices: _nextUpDays,
          describe: (days) => days == 0 ? t('next_up_always') : t('next_up_within', {'time': plural('days', days)}),
        ),
        SettingRow.flag(preferences.isNextUpMerged, label: t('home_merged'), icon: AppIcons.collection),
        SettingRow.flag(preferences.hasSuggestions, label: t('home_suggestions'), icon: AppIcons.star),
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
}

/// All rows of the home screen from the top: those of the official apps with what is in them, and what someone pinned.
class _RowsPage extends StatelessWidget {
  const _RowsPage();

  @override
  Widget build(BuildContext context) {
    final Session(:home, :preferences) = SessionScope.of(context);
    return Observe(
      preferences.pinnedRows,
      builder: (context, _) => SettingsPage(
        title: t('home_rows'),
        rows: [
          for (final row in home.rows.all)
            switch (row) {
              HomeSlot(:final index) => SettingRow(
                label: _nameOf(row),
                setting: home.slots[index],
                detail: () => _describe(home.sectionIn(index)),
                onSelect: (context) => unawaited(_choose(context, index)),
              ),
              PinnedRow() => SettingRow(
                label: row.name,
                detail: () => _describeKind(row.type),
                onSelect: (context) => unawaited(_move(context, row)),
              ),
            },
        ],
      ),
    );
  }

  static String _nameOf(HomeRow row) => switch (row) {
    HomeSlot(:final index) => t('home_row', {'number': index + 1}),
    PinnedRow(:final name) => name,
  };

  static String _describeKind(BaseItemKind type) => switch (type) {
    BaseItemKind.boxSet => t('collection'),
    BaseItemKind.playlist => t('playlist'),
    _ => t('genre'),
  };

  Future<void> _choose(BuildContext context, int slot) async {
    final Session(:home, :profile) = SessionScope.of(context);
    final current = home.sectionIn(slot);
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

  /// Offers every place under a row with something in it.
  Future<void> _move(BuildContext context, PinnedRow row) async {
    final Session(:home) = SessionScope.of(context);
    final rows = home.rows;
    final chosen = await showOptions<VoidCallback>(
      context,
      title: row.name,
      options: [
        Option(value: () => rows.move(row, under: null), label: t('home_place_top'), icon: AppIcons.moveToTop),
        for (final other in rows.all)
          if (_contentOf(home, other) case final String content when other != row)
            Option(
              value: () => rows.move(row, under: other),
              label: t('home_place', {'row': content}),
              icon: AppIcons.move,
            ),
        Option(value: () => rows.remove(row.id), label: t('home_unpin'), icon: AppIcons.delete),
      ],
    );
    chosen?.value();
  }

  static String? _contentOf(Home home, HomeRow row) => switch (row) {
    PinnedRow(:final name) => name,
    HomeSlot(:final index) => switch (home.sectionIn(index)) {
      HomeSection.none => null,
      final section => _describe(section),
    },
  };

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
        placeholder: const UnderListHead(child: LoadingPanel()),
        onFailure: SettingsPage.showFailure,
        builder: (context, folders) => folders.isEmpty
            ? UnderListHead(child: Text(t('libraries_combine_none'), style: TextStyles.heading))
            : SettingList(
                rows: [
                  for (final folder in folders) SettingRow.flag(arrangement.isGrouped(folder), label: folder.name),
                ],
              ),
      ),
    );
  }
}
