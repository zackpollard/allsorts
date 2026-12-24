import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/clock.dart';
import '../../components/item_card.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_shelves.dart';
import 'live_tv_actions.dart';

/// What was recorded. Where cards are small, what is being recorded now stands above them, with both ways to watch it: a
/// card can be pressed for one thing only.
class RecordingsView extends StatefulWidget {
  const RecordingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<RecordingsView> createState() => _RecordingsViewState();
}

class _RecordingsViewState extends State<RecordingsView> {
  late final LiveTv _liveTv = SessionScope.of(context).liveTv;
  late final void Function() _stop;
  List<TimerInfoDto> _running = const [];

  @override
  void initState() {
    super.initState();
    _stop = _liveTv.revision.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  /// All the others are worth showing without them.
  Future<void> _load() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final timers = await _liveTv.getRunningTimers();
      if (mounted) {
        setState(() => _running = timers);
      }
    } on Exception catch (error, stack) {
      logger.error('What is being recorded did not load', error, stack);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasRows = !Room.of(context).isAmple;
    return LiveShelves(
      key: ValueKey(hasRows),
      list: (liveTv) => [
        for (final shelf in liveTv.getRecordingShelves())
          if (!hasRows || shelf.kind != ShelfKind.recordings) shelf,
      ],
      emptyMessage: t('recordings_empty'),
      focusNode: widget.focusNode,
      above: [
        if (hasRows)
          for (final (index, timer) in _running.indexed)
            Section.flowing(
              id: timer.id,
              builder: (node, {required isAutofocused}) => _RunningRecording(
                timer: timer,
                title: index == 0 ? t('recording_now') : null,
                focusNode: node,
                isAutofocused: isAutofocused,
              ),
            ),
      ],
    );
  }
}

class _RunningRecording extends StatelessWidget {
  const _RunningRecording({
    required this.timer,
    required this.title,
    required this.focusNode,
    required this.isAutofocused,
  });

  static const _picture = Size(128, 72);

  final TimerInfoDto timer;

  /// What the first one says about all of them.
  final String? title;
  final FocusNode focusNode;
  final bool isAutofocused;

  @override
  Widget build(BuildContext context) => EveryMinute(
    builder: (context, _) {
      final programme = Programme.ofTimer(timer);
      final now = SessionScope.of(context).liveTv.now();
      return programme == null
          ? const SizedBox()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title case final String title) ShelfTitle(title, isActive: false),
                Padding(
                  padding: Room.marginsOf(context).copyWith(bottom: 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Pressable(
                        onPress: () => openPlanned(context, programme),
                        onHold: () => showPlannedMenu(context, programme),
                        child: _buildWords(programme, now),
                      ),
                      ButtonRow(
                        focusNode: focusNode,
                        isAutofocused: isAutofocused,
                        actions: [for (final action in runningActions(context, programme)) action.toButton()],
                      ),
                    ],
                  ),
                ),
              ],
            );
    },
  );

  Widget _buildWords(Programme programme, DateTime now) => Row(
    spacing: 14,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(Sizes.radius),
        child: SizedBox.fromSize(
          size: _picture,
          child: ArtworkImage(
            artwork: timer.programInfo?.wide ?? programme.channelLogo,
            width: _picture.width,
            icon: AppIcons.record,
          ),
        ),
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(programme.name, style: TextStyles.label, maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(
              [
                ?programme.channelName,
                if (programme.isOnAt(now)) t('time_left', {'time': formatRuntime(programme.end.difference(now))}),
              ].join(' · '),
              style: TextStyles.small,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            ProgressLine(progress: programme.progressAt(now), height: 4),
          ],
        ),
      ),
    ],
  );
}
