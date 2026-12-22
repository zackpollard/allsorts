import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/button_row.dart';
import '../components/load_view.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/spinner.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'player_controls.dart';
import 'settings/settings_view.dart';

/// Shows whatever video the player has, and lets the remote control it.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Services _services = ServicesScope.of(context);
  late final QueuePlayer _player = SessionScope.of(context).player;
  late final Playback _playback = _player.playback;
  final _screen = FocusNode();
  final _buttons = FocusNode();
  late final List<void Function()> _stops;
  late final StreamSubscription<PlaybackNotice> _notices;
  Timer? _hide;
  Timer? _noticeEnd;
  bool _hasControls = true;
  int _heldSeeks = 0;
  String? _notice;

  QueuePhase get _queuePhase => _player.state.value.phase;

  PlaybackPhase get _phase => _playback.state.value.phase;

  BaseItemDto? get _next => _player.queue.state.value.after?.item;

  @override
  void initState() {
    super.initState();
    _stops = [
      _playback.state.listen(_onPlayback),
      _player.state.listen(_onQueue),
      _player.queue.state.listen((_) => setState(() {})),
    ];
    _notices = _playback.notices.listen(_onNotice);
    _hideSoon();
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    unawaited(_notices.cancel());
    _hide?.cancel();
    _noticeEnd?.cancel();
    _screen.dispose();
    _buttons.dispose();
    super.dispose();
  }

  void _onPlayback(PlaybackState state) {
    setState(() {});
    if (state.phase == PlaybackPhase.playing) {
      _hideSoon();
    }
  }

  void _onQueue(QueuePlayerState state) {
    if (state.phase == QueuePhase.upNext) {
      // Close a menu that is still open.
      final route = ModalRoute.of(context);
      Navigator.of(context).popUntil((other) => other == route);
    }
    setState(() => _hasControls = _hasControls || state.phase == QueuePhase.loading);
  }

  void _onNotice(PlaybackNotice notice) {
    _noticeEnd?.cancel();
    _noticeEnd = Timer(noticeDuration, () => setState(() => _notice = null));
    setState(
      () => _notice = switch (notice) {
        PlaybackNotice.deliveryChanged => t('player_notice_delivery'),
        PlaybackNotice.qualityLowered => t('player_notice_quality'),
        PlaybackNotice.subtitlesSlow => t('player_notice_subtitles_slow'),
        PlaybackNotice.subtitlesFailed => t('player_notice_subtitles'),
        PlaybackNotice.speedRefused => t('player_notice_speed'),
      },
    );
  }

  void _showControls() {
    if (!_hasControls) {
      setState(() => _hasControls = true);
    }
    _hideSoon();
  }

  void _hideSoon() {
    _hide?.cancel();
    _hide = Timer(controlsTimeout, () {
      if (_phase == PlaybackPhase.playing && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _hideControls();
      }
    });
  }

  void _hideControls() {
    setState(() => _hasControls = false);
    _screen.requestFocus();
  }

  bool _onPress(RemotePress press) {
    if (_isCovered) {
      return false;
    }

    _showControls();
    switch (press.key) {
      case RemoteKey.left || RemoteKey.rewind:
        _seek(press, -1);
      case RemoteKey.right || RemoteKey.forward:
        _seek(press, 1);
      case RemoteKey.down:
        _buttons.requestFocus();
      case RemoteKey.up:
        _screen.requestFocus();
      case RemoteKey.select || RemoteKey.playPause when !press.isRepeat:
        unawaited(_player.togglePause());
      case RemoteKey.play:
        unawaited(_player.unpause());
      case RemoteKey.pause:
        unawaited(_player.pause());
      case RemoteKey.stop:
        Navigator.of(context).pop();
      case RemoteKey.next:
        unawaited(_player.next());
      case RemoteKey.previous:
        unawaited(_player.previous());
      case _:
        break;
    }
    return true;
  }

  /// Holding the key covers ground faster and faster.
  void _seek(RemotePress press, int direction) {
    _heldSeeks = press.isRepeat ? _heldSeeks + 1 : 0;
    final step = seekSteps[(_heldSeeks ~/ repeatsPerSeekStep).clamp(0, seekSteps.length - 1)];
    unawaited(_player.seekBy(step * direction));
  }

  Future<void> _chooseAudio() async {
    final state = _playback.state.value;
    final choice = await showOptions(
      context,
      title: t('audio'),
      selected: state.audioIndex,
      options: _trackOptions(state.audioStreams),
    );
    if (choice != null) {
      await _playback.selectAudio(choice.value);
    }
  }

  Future<void> _chooseSubtitles() async {
    final state = _playback.state.value;
    final choice = await showOptions(
      context,
      title: t('subtitles'),
      selected: state.subtitleIndex ?? noSubtitles,
      options: [
        Option(value: noSubtitles, label: t('off')),
        ..._trackOptions(state.subtitleStreams),
      ],
    );
    if (choice != null) {
      await _playback.selectSubtitle(choice.value == noSubtitles ? null : choice.value);
    }
  }

  Future<void> _chooseQuality() async {
    final choice = await chooseQuality(context, _playback.state.value.maxBitrate);
    if (choice != null) {
      await _playback.setMaxBitrate(choice.value);
    }
  }

  List<Option<int>> _trackOptions(List<MediaStream> streams) => [
    for (final stream in streams)
      Option(value: stream.index!, label: stream.displayTitle ?? stream.language ?? '${stream.index}'),
  ];

  List<RowAction> _actions(PlaybackState state) => [
    if (state.audioStreams.length > 1)
      RowAction(label: t('audio'), icon: AppIcons.audio, onSelect: () => unawaited(_chooseAudio())),
    if (state.subtitleStreams.isNotEmpty)
      RowAction(label: t('subtitles'), icon: AppIcons.subtitles, onSelect: () => unawaited(_chooseSubtitles())),
    RowAction(label: t('quality'), icon: AppIcons.quality, onSelect: () => unawaited(_chooseQuality())),
    if (_next != null)
      RowAction(label: t('next_episode'), icon: AppIcons.next, onSelect: () => unawaited(_player.next())),
  ];

  /// Back first puts the controls away, then leaves.
  bool get _canLeave => !_hasControls || _phase != PlaybackPhase.playing || _isCovered;

  /// Something is in front of the video that needs an answer first.
  bool get _isCovered =>
      _queuePhase == QueuePhase.upNext || _queuePhase == QueuePhase.failed || _phase == PlaybackPhase.failed;

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
    final queue = _player.state.value;
    return PopScope(
      canPop: _canLeave,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : _hideControls(),
      child: RemoteArea(
        focusNode: _screen,
        isAutofocused: true,
        onPress: _onPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Nothing may be painted under this: the video is behind the app.
            _services.platform.buildVideo(context),
            if (_isWaiting(state)) const Center(child: Spinner(size: 64)),
            if (_hasControls && !_isOver(state))
              PlayerControls(playback: _playback, focusNode: _buttons, actions: _actions(state)),
            Observe(_playback.subtitle, builder: (context, text) => _SubtitleText(text.main, isRaised: _hasControls)),
            if (_notice case final String notice) _Notice(notice),
            if (queue.failure case final Exception error)
              _Cover(
                child: ErrorPanel(message: describeError(error), onRetry: () => unawaited(_player.retry())),
              )
            else if (state.phase == PlaybackPhase.failed)
              _Cover(
                child: ErrorPanel(message: _describe(state.problem), onRetry: () => unawaited(_player.retry())),
              )
            else if (_next case final BaseItemDto next when queue.phase == QueuePhase.upNext)
              _Cover(
                child: _UpNext(next: next, seconds: queue.secondsLeft, onPlay: () => unawaited(_player.next())),
              ),
          ],
        ),
      ),
    );
  }

  bool _isWaiting(PlaybackState state) {
    final isLoading = state.phase == PlaybackPhase.loading || state.phase == PlaybackPhase.stopped;
    return !_isCovered && (isLoading || state.isStalled);
  }

  bool _isOver(PlaybackState state) => state.item == null || _isCovered || state.phase == PlaybackPhase.ended;

  String _describe(PlaybackProblem? problem) => switch (problem) {
    PlaybackProblem.serverUnreachable => t('error_server_unreachable'),
    PlaybackProblem.notAllowed => t('player_error_not_allowed'),
    _ => t('player_error_unplayable'),
  };
}

/// Something that needs an answer before the video can go on, so it takes the remote.
class _Cover extends StatefulWidget {
  const _Cover({required this.child});

  final Widget child;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  final _scope = FocusScopeNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scope.requestFocus());
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    node: _scope,
    child: ColoredBox(color: Palette.scrim, child: widget.child),
  );
}

class _SubtitleText extends StatelessWidget {
  const _SubtitleText(this.text, {required this.isRaised});

  final String text;
  final bool isRaised;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: Padding(
      padding: EdgeInsets.fromLTRB(140, 0, 140, isRaised ? 210 : 46),
      child: Text(text, style: TextStyles.subtitle, textAlign: TextAlign.center),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Container(
      margin: const EdgeInsets.only(top: 40),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: Text(text, style: TextStyles.label),
    ),
  );
}

class _UpNext extends StatelessWidget {
  const _UpNext({required this.next, required this.seconds, required this.onPlay});

  final BaseItemDto next;

  /// Null when it waits to be asked.
  final int? seconds;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(
          seconds == null ? t('next_episode') : t('up_next', {'seconds': seconds!}),
          style: TextStyles.heading.copyWith(color: Palette.textMuted),
        ),
        Text(next.name ?? '', style: TextStyles.display, textAlign: TextAlign.center),
        Text(formatFacts(next).join('   '), style: TextStyles.small),
        const SizedBox(height: 10),
        ButtonRow(
          isAutofocused: true,
          actions: [
            RowAction(label: t('play'), icon: AppIcons.play, onSelect: onPlay),
            RowAction(label: t('back'), onSelect: () => Navigator.of(context).pop()),
          ],
        ),
      ],
    ),
  );
}
