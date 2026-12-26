import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../download_words.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../quality_words.dart';
import '../../scope.dart';
import '../custom_quality.dart';
import '../settings/settings_page.dart';

/// How things are taken along on this device.
Future<void> openDownloadSettings(BuildContext context) async {
  final Services(:platform, :logger) = ServicesScope.of(context);
  var places = const <TitlePlace>[];
  try {
    places = await platform.titles!.findPlaces();
  } on Exception catch (error, stack) {
    logger.error('Nobody knows where downloads can go', error, stack);
  }
  if (context.mounted) {
    openSettings(
      context,
      title: t('downloads'),
      rows: downloadRows(context, places: places),
    );
  }
}

/// With several [places] one of them can be chosen.
List<SettingRow> downloadRows(BuildContext context, {List<TitlePlace> places = const []}) {
  final Services(:preferences) = ServicesScope.of(context);
  final Session(:profile, preferences: person) = SessionScope.of(context);
  final chosen = preferences.downloadPlace;
  // Whoever gets everything as it is has nothing to choose, unless they chose something before.
  bool isShown(Setting<Quality?> quality, BaseItemKind type) =>
      profile.canShrink(BaseItemDto.of(type: type)) || quality.value != Quality.best;
  return [
    if (isShown(person.downloadQuality, BaseItemKind.movie))
      _qualityRow(
        person.downloadQuality,
        label: t('download_quality'),
        steps: downloadQualitySteps,
        custom: person.customDownloadQuality,
      ),
    if (isShown(person.musicDownloadQuality, BaseItemKind.audio))
      _qualityRow(person.musicDownloadQuality, label: t('music_quality'), steps: musicQualitySteps),
    SettingRow.flag(
      preferences.downloadsMayCost,
      label: t('download_over_mobile'),
      icon: AppIcons.phone,
      about: t('download_over_mobile_about'),
    ),
    if (places.length > 1 || chosen.value.isNotEmpty)
      SettingRow.choice(
        chosen,
        label: t('download_place'),
        icon: AppIcons.folder,
        choices: {for (final place in places) place.id, chosen.value}.toList(),
        describe: (id) => id.isEmpty
            ? t('this_device')
            : places.where((place) => place.id == id).firstOrNull?.name ?? t('download_card'),
        explain: (id) => switch (places.where((place) => place.id == id).firstOrNull) {
          final TitlePlace place => t('download_free', {'free': formatSize(place.free)}),
          null => t('download_card_missing'),
        },
      ),
    SettingRow.flag(
      preferences.removesWatched,
      label: t('download_removes_watched'),
      icon: AppIcons.watched,
      about: t('download_removes_watched_about'),
    ),
    SettingRow(label: t('download_remove_all'), icon: AppIcons.delete, onSelect: (context) => _removeAll(context)),
  ];
}

/// In what quality things come unless somebody says otherwise, and what an hour of that takes.
///
/// Where somebody may put one together, that is remembered in [custom].
SettingRow _qualityRow(
  Setting<Quality?> setting, {
  required String label,
  required List<int> steps,
  Setting<CustomQuality?>? custom,
}) => SettingRow(
  label: label,
  icon: AppIcons.quality,
  setting: setting,
  detail: () => _describe(setting.value),
  onSelect: (context) => _chooseQuality(context, setting, label: label, steps: steps, custom: custom),
);

String _describe(Quality? quality) => quality == null ? t('download_ask') : describeDownloadQuality(quality);

Future<void> _chooseQuality(
  BuildContext context,
  Setting<Quality?> setting, {
  required String label,
  required List<int> steps,
  required Setting<CustomQuality?>? custom,
}) async {
  final (current, last) = (setting.value, custom?.value);
  final own = current?.custom;
  final chosen = await showOptions(
    context,
    title: label,
    selected: (quality: current, isOwn: own != null),
    options: [
      for (final quality in [Quality.best, null, ...steps.map(Quality.upTo)])
        Option(
          value: (quality: quality, isOwn: false),
          label: _describe(quality),
          detail: switch (quality?.most) {
            final int most => describeHour(most),
            null => null,
          },
        ),
      if (custom != null)
        Option(
          value: (quality: own == null ? null : current, isOwn: true),
          label: own == null ? t('quality_custom') : describeQuality(current!),
          detail: own != null || last == null ? null : describeCustom(last),
        ),
    ],
  );
  if (chosen == null) {
    return;
  }

  final (:quality, :isOwn) = chosen.value;
  if (!isOwn) {
    setting.value = quality;
    return;
  }
  if (!context.mounted) {
    return;
  }

  final session = SessionScope.of(context);
  final made = await putQualityTogether(
    context,
    start: own ?? last ?? beginCustom(current: current ?? Quality.best),
    codecs: session.here!.listCodecs(),
    findSwitchedOff: () => _findSwitchedOff(session),
    isReady: own == null && last != null,
  );
  if (made != null) {
    custom!.value = made;
    setting.value = Quality.custom(made);
  }
}

/// No title is at hand here, so one of the library has to do.
Future<Set<String>> _findSwitchedOff(Session session) async => switch (await session.library.findVideo()) {
  final BaseItemDto video => await session.here!.findSwitchedOff(video),
  null => const {},
};

Future<void> _removeAll(BuildContext context) async {
  final PersonDownloads? here = SessionScope.of(context).here;
  if (await confirm(
    context,
    question: t('download_remove_all_question'),
    detail: t('download_remove_all_detail'),
    yes: t('remove'),
    isGrave: true,
  )) {
    await here!.removeAll();
  }
}
