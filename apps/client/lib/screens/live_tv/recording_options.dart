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

/// Takes back what was planned. A recording can begin long before its programme, and nobody is told when it does, so
/// this asks the server whether there is something to lose.
Future<void> cancelRecording(BuildContext context, String timerId) async {
  final liveTv = SessionScope.of(context).liveTv;
  TimerInfoDto? timer;
  await attempt(context, () async => timer = await holdWhile(context, liveTv.getTimer(timerId)));
  if (timer == null || !context.mounted) {
    return;
  }

  await (timer!.status == RecordingStatus.inProgress
      ? stopRecording(context, timerId)
      : attempt(context, () => liveTv.cancelTimer(timerId), done: t('recording_cancelled')));
}

/// Asks first, because what is missed cannot be recorded again.
Future<void> stopRecording(BuildContext context, String timerId) async {
  final liveTv = SessionScope.of(context).liveTv;
  final isSure = await confirm(
    context,
    question: t('recording_stop_question'),
    detail: t('recording_stop_detail'),
    yes: t('recording_stop'),
    isGrave: true,
  );
  if (isSure && context.mounted) {
    await attempt(context, () => liveTv.cancelTimer(timerId), done: t('recording_stopped'));
  }
}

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
            unawaited(cancelRecording(context, timerId));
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
