import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/quiet_panel.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_tv_actions.dart';
import 'live_tv_load.dart';
import 'programme_rows.dart';
import 'recording_options.dart';

/// What is being recorded and what will be, day by day.
class ScheduleView extends StatelessWidget {
  const ScheduleView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => LiveTvLoad(
    focusNode: focusNode,
    load: (liveTv) async {
      final [running, planned] = await Future.wait([liveTv.getRunningTimers(), liveTv.getSchedule()]);
      return [...running, ...planned];
    },
    builder: (context, timers) => timers.isEmpty
        ? QuietPanel(message: t('schedule_empty'), icon: AppIcons.schedule, focusNode: focusNode)
        : Padding(
            padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter - TimerRows.inset),
            child: TimerRows(timers: timers, focusNode: focusNode, isAutofocused: true),
          ),
  );
}

/// Recordings that are planned, or running.
class TimerRows extends StatelessWidget {
  const TimerRows({super.key, required this.timers, required this.focusNode, this.isAutofocused = false});

  /// Room in each row before its text begins.
  static const inset = 17.0;

  final List<TimerInfoDto> timers;
  final FocusNode focusNode;
  final bool isAutofocused;

  /// A timer that was set by hand has no programme.
  bool _hasProgramme(Programme programme) => programme.id != programme.timerId;

  void _open(BuildContext context, Programme programme) {
    if (_hasProgramme(programme)) {
      openProgramme(context, programme.id);
    } else if (SessionScope.of(context).liveTv.canRecord) {
      unawaited(showRecordingOptions(context, programme.timerId!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final programmes = [for (final timer in timers) ?Programme.ofTimer(timer)];
    return ProgrammeRows(
      count: programmes.length,
      at: programmes.elementAtOrNull,
      focusNode: focusNode,
      isAutofocused: isAutofocused,
      onSelect: (programme) => _open(context, programme),
      onHold: (programme) =>
          _hasProgramme(programme) ? unawaited(showProgrammeMenu(context, programme)) : _open(context, programme),
    );
  }
}
