import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/dialog.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../attempt.dart';

/// Minutes to record before the beginning and after the end.
const _paddings = [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120];

/// How much earlier to start and how much later to stop. Every choice is saved at once.
Future<void> showRecordingOptions(BuildContext context, String timerId) async {
  final liveTv = SessionScope.of(context).liveTv;
  TimerInfoDto? timer;
  await attempt(context, () async => timer = await holdWhile(context, liveTv.getTimer(timerId)));
  if (timer == null || !context.mounted) {
    return;
  }

  await showPanel<void>(
    context,
    title: timer!.name ?? '',
    builder: (panel) => SettingList(
      rows: [
        ...paddingRows(
          timer!.json,
          onChanged: (changed) => unawaited(attempt(context, () => liveTv.saveTimer(TimerInfoDto(changed)))),
        ),
        SettingRow(
          label: t('recording_cancel'),
          icon: AppIcons.close,
          onSelect: (panel) {
            Navigator.of(panel).pop();
            unawaited(attempt(context, () => liveTv.cancelTimer(timerId), done: t('recording_cancelled')));
          },
        ),
      ],
    ),
  );
}

/// The two rows a single recording and a rule for a series have in common. [json] is either of them,
/// and is changed along with the choices.
List<SettingRow> paddingRows(Map<String, Object?> json, {required ValueChanged<Map<String, Object?>> onChanged}) => [
  for (final (key, label) in [
    ('PrePaddingSeconds', t('recording_start_early')),
    ('PostPaddingSeconds', t('recording_stop_late')),
  ])
    _paddingRow(json, key, label: label, onChanged: onChanged),
];

SettingRow _paddingRow(
  Map<String, Object?> json,
  String key, {
  required String label,
  required ValueChanged<Map<String, Object?>> onChanged,
}) {
  final minutes = Observable(((json[key] as num?) ?? 0) ~/ Duration.secondsPerMinute)
    ..listen((minutes) {
      json[key] = minutes * Duration.secondsPerMinute;
      onChanged(json);
    });
  return SettingRow.choice(
    minutes,
    label: label,
    choices: {..._paddings, minutes.value}.toList()..sort(),
    describe: (minutes) => minutes == 0 ? t('recording_on_time') : plural('minutes', minutes),
  );
}
