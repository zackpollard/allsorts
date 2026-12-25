import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/clock.dart';
import '../../components/item_card.dart';
import '../../components/kept_page.dart';
import '../../components/room.dart';
import '../../components/section_column.dart';
import '../../components/shelf_row.dart';
import '../../components/single_stop.dart';
import '../../components/while_in_front.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_shelves.dart';
import 'live_tv_actions.dart';

/// What was recorded, and what is being recorded now.
class RecordingsView extends StatelessWidget {
  const RecordingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Room.of(context).isAmple
      ? LiveShelves(
          list: (liveTv) => liveTv.getRecordingShelves(),
          emptyMessage: t('recordings_empty'),
          focusNode: focusNode,
        )
      : _RowsAbove(focusNode: focusNode);
}

/// Where cards are small, what is being recorded now stands above them, with both ways to watch it: a card can be
/// pressed for one thing only.
class _RowsAbove extends StatefulWidget {
  const _RowsAbove({required this.focusNode});

  final FocusNode focusNode;

  @override
  State<_RowsAbove> createState() => _RowsAboveState();
}

class _RowsAboveState extends State<_RowsAbove> {
  late final Session _session = SessionScope.of(context);
  late final List<void Function()> _stops;
  List<TimerInfoDto> _running = const [];

  /// Why the last answer never came.
  Exception? _failure;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _stops = [
      for (final revision in [_session.liveTv.revision, _session.library.revision])
        revision.listen((_) => KeptPage.whenShown(context, _load)),
    ];
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  /// A recording ends while nobody touches anything, often some minutes after its programme.
  void _renew() {
    final now = _session.liveTv.now();
    if (_running.any((timer) => Programme.ofTimer(timer)?.isOverAt(now) ?? true)) {
      KeptPage.whenShown(context, _load);
    }
  }

  /// Nothing else says that the server can be reached again after a single question went wrong.
  void _retry() {
    if (_failure is ServerUnreachable) {
      unawaited(_load());
    }
  }

  /// All the others are worth showing without them.
  Future<void> _load() async {
    final logger = ServicesScope.of(context).logger;
    final attempt = ++_attempt;
    _failure = null;
    try {
      final timers = await _session.liveTv.getRunningTimers();
      if (mounted && attempt == _attempt) {
        setState(() => _running = timers);
      }
    } on Exception catch (error, stack) {
      logger.error('What is being recorded did not load', error, stack);
      if (attempt == _attempt) {
        _failure = error;
      }
    }
  }

  @override
  Widget build(BuildContext context) => WhileInFront(
    every: programmeTick,
    catchesUp: true,
    onTurn: _renew,
    child: WhileInFront(
      every: retryDelay,
      onTurn: _retry,
      child: LiveShelves(
        list: (liveTv) => [
          for (final shelf in liveTv.getRecordingShelves())
            if (shelf.kind != ShelfKind.recordings) shelf,
        ],
        emptyMessage: t('recordings_empty'),
        focusNode: widget.focusNode,
        above: _buildAbove(),
        renewAbove: _load,
      ),
    ),
  );

  List<Section> _buildAbove() {
    final sections = <Section>[];
    for (final timer in _running) {
      final programme = Programme.ofTimer(timer);
      if (programme == null) {
        continue;
      }

      final title = sections.isEmpty ? t('recording_now') : null;
      sections.add(
        Section.flowing(
          id: timer.id,
          builder: (node, {required isAutofocused}) => _RunningRecording(
            programme: programme,
            picture: timer.programInfo?.wide ?? programme.channelLogo,
            title: title,
            focusNode: node,
            isAutofocused: isAutofocused,
          ),
        ),
      );
      if (runningActions(context, programme).isNotEmpty) {
        sections.add(
          Section.flowing(
            id: '${timer.id} watch',
            isAttached: true,
            builder: (node, {required isAutofocused}) => _WaysToWatch(programme: programme, focusNode: node),
          ),
        );
      }
    }
    return sections;
  }
}

/// What it is, and how far. Everything that can be done about it is one press from there.
class _RunningRecording extends StatelessWidget {
  const _RunningRecording({
    required this.programme,
    required this.picture,
    required this.title,
    required this.focusNode,
    required this.isAutofocused,
  });

  static const _picture = Size(128, 72);

  /// How much larger than what is in it the highlight is.
  static const _air = 8.0;

  final Programme programme;
  final Artwork? picture;

  /// What the first one says about all of them.
  final String? title;
  final FocusNode focusNode;
  final bool isAutofocused;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title case final String title) ShelfTitle(title, isActive: false),
      Padding(
        padding: Room.marginsOf(context).copyWith(bottom: 10),
        child: SingleStop(
          focusNode: focusNode,
          isAutofocused: isAutofocused,
          onSelect: () => openPlanned(context, programme),
          onHold: () => showPlannedMenu(context, programme),
          builder: (context, {required isFocused}) => Stack(
            clipBehavior: Clip.none,
            children: [
              if (isFocused)
                Positioned.fill(
                  left: -_air,
                  top: -_air,
                  right: -_air,
                  bottom: -_air,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Palette.surfaceRaised,
                      borderRadius: BorderRadius.circular(Sizes.radius),
                      border: Border.all(color: Palette.focus, width: 3),
                    ),
                  ),
                ),
              EveryMinute(builder: (context, _) => _buildWords(SessionScope.of(context).liveTv.now())),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _buildWords(DateTime now) => Row(
    spacing: 14,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(Sizes.radius),
        child: SizedBox.fromSize(
          size: _picture,
          child: ArtworkImage(artwork: picture, width: _picture.width, icon: AppIcons.record),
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

/// From its beginning, or live for as long as it is on.
class _WaysToWatch extends StatelessWidget {
  const _WaysToWatch({required this.programme, required this.focusNode});

  final Programme programme;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context).copyWith(bottom: 22),
    child: EveryMinute(
      builder: (context, _) => ButtonRow(
        focusNode: focusNode,
        actions: [for (final action in runningActions(context, programme)) action.toButton()],
      ),
    ),
  );
}
