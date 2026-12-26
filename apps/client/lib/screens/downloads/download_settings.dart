import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/dialog.dart';
import '../../components/setting_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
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
  final chosen = preferences.downloadPlace;
  return [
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
