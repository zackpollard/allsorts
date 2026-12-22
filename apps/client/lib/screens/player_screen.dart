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
import 'settings_view.dart';

/// Plays an item and, for a series, what follows it.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.itemId, required this.from});

  final String itemId;
  final Duration from;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> with WidgetsBindingObserver {
  static const _noSubtitles = -1;

  late final Session _session = SessionScope.of(context);
  late final Services _services = ServicesScope.of(context);
  late final Playback _playback = _session.newPlayback();
  late final Timer _ticker;
  late final void Function() _stopState;
  late final StreamSubscription<PlaybackNotice> _notices;
  final _screen = FocusNode();
  final _buttons = FocusNode();

  late String _itemId = widget.itemId;
  late Duration _from = widget.from;
  BaseItemDto? _next;
  Exception? _loadError;
  bool _hasControls = true;
  Timer? _hide;
  String? _notice;
  Timer? _noticeEnd;
  int? _countdown;
  Timer? _countdownTimer;
  int _heldSeeks = 0;

  /// Completes when the app can be seen again. Null while it can.
  Completer<void>? _hidden;

  PlaybackPhase get _phase => _playback.state.value.phase;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(playbackTick, (_) => unawaited(_playback.tick()));
    _stopState = _playback.state.listen(_onState);
    _notices = _playback.notices.listen(_onNotice);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open(widget.itemId, from: widget.from));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.cancel();
    _stopState();
    unawaited(_notices.cancel());
    _hide?.cancel();
    _noticeEnd?.cancel();
    _countdownTimer?.cancel();
    unawaited(_playback.stop());
    _screen.dispose();
    _buttons.dispose();
    super.dispose();
  }

  /// The TV takes the player away from hidden apps, so give it back in good order.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _hidden ??= Completer();
      unawaited(_playback.suspend());
      _showControls();
    }
    if (state == AppLifecycleState.resumed) {
      _hidden?.complete();
      _hidden = null;
    }
  }

  Future<void> _open(String itemId, {required Duration from}) async {
    _itemId = itemId;
    _from = from;
    setState(() {
      _loadError = null;
      _next = null;
      _countdown = null;
    });
    // The previous episode must not run on, or even end, while the next one loads.
    final stopped = _playback.stop();
    try {
      final item = await _session.library.getItem(itemId);
      await stopped;
      await _hidden?.future;
      if (!mounted) {
        return;
      }

      unawaited(_playback.start(item, from: from, maxBitrate: _services.preferences.maxBitrate.value));
      _showControls();
      final next = await _session.library.getEpisodeAfter(item);
      if (mounted && _playback.state.value.item?.id == item.id) {
        setState(() => _next = next);
      }
    } on Exception catch (error, stack) {
      _services.logger.error('Could not open the item', error, stack);
      if (mounted && _playback.state.value.item?.id != itemId) {
        setState(() => _loadError = error);
      }
    }
  }

  void _onState(PlaybackState state) {
    setState(() {});
    if (state.phase == PlaybackPhase.ended && _countdown == null) {
      _onEnded();
    }
    if (state.phase == PlaybackPhase.playing) {
      _hideSoon();
    }
  }

  void _onEnded() {
    // Close a menu that is still open.
    final route = ModalRoute.of(context);
    Navigator.of(context).popUntil((other) => other == route);
    if (_next == null) {
      Navigator.of(context).pop();
      return;
    }

    if (!_services.preferences.isAutoplayOn.value) {
      setState(() => _countdown = 0);
      return;
    }

    setState(() => _countdown = upNextCountdown);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_hidden != null) {
        return;
      }

      if (_countdown! <= 1) {
        _playNext();
      } else {
        setState(() => _countdown = _countdown! - 1);
      }
    });
  }

  void _retry() {
    final isLoaded = _loadError == null && _playback.state.value.source != null;
    unawaited(isLoaded ? _playback.retry() : _open(_itemId, from: _from));
  }

  void _playNext() {
    _countdownTimer?.cancel();
    if (_next case final BaseItemDto next) {
      unawaited(_open(next.id!, from: Duration.zero));
    }
  }

  void _onNotice(PlaybackNotice notice) {
    _noticeEnd?.cancel();
    _noticeEnd = Timer(noticeDuration, () => setState(() => _notice = null));
    setState(
      () => _notice = switch (notice) {
        PlaybackNotice.deliveryChanged => t('player_notice_delivery'),
        PlaybackNotice.qualityLowered => t('player_notice_quality'),
        PlaybackNotice.subtitlesFailed => t('player_notice_subtitles'),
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
    final isBusy = _countdown != null || _phase == PlaybackPhase.failed || _loadError != null;
    if (isBusy) {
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
        unawaited(_playback.togglePause());
      case RemoteKey.play:
        unawaited(_playback.play());
      case RemoteKey.pause:
        unawaited(_playback.pause());
      case RemoteKey.stop:
        Navigator.of(context).pop();
      case RemoteKey.next when _next != null:
        _playNext();
      case _:
        break;
    }
    return true;
  }

  /// Holding the key covers ground faster and faster.
  void _seek(RemotePress press, int direction) {
    _heldSeeks = press.isRepeat ? _heldSeeks + 1 : 0;
    final step = seekSteps[(_heldSeeks ~/ repeatsPerSeekStep).clamp(0, seekSteps.length - 1)];
    unawaited(_playback.seekBy(step * direction));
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
      selected: state.subtitleIndex ?? _noSubtitles,
      options: [
        Option(value: _noSubtitles, label: t('off')),
        ..._trackOptions(state.subtitleStreams),
      ],
    );
    if (choice != null) {
      await _playback.selectSubtitle(choice.value == _noSubtitles ? null : choice.value);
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
    if (_next != null) RowAction(label: t('next_episode'), icon: AppIcons.next, onSelect: _playNext),
  ];

  /// Back first puts the controls away, then leaves.
  bool get _canLeave => !_hasControls || _phase != PlaybackPhase.playing || _countdown != null;

  @override
  Widget build(BuildContext context) {
    final state = _playback.state.value;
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
            Observe(_playback.subtitle, builder: (context, text) => _SubtitleText(text, isRaised: _hasControls)),
            if (_notice case final String notice) _Notice(notice),
            if (_loadError case final Exception error)
              _Cover(
                child: ErrorPanel(message: describeError(error), onRetry: _retry),
              ),
            if (state.phase == PlaybackPhase.failed)
              _Cover(
                child: ErrorPanel(message: _describe(state.problem), onRetry: _retry),
              ),
            if (_countdown case final int seconds when _next != null)
              _Cover(
                child: _UpNext(next: _next!, seconds: seconds, onPlay: _playNext),
              ),
          ],
        ),
      ),
    );
  }

  bool _isWaiting(PlaybackState state) {
    final isLoading = state.phase == PlaybackPhase.loading || state.phase == PlaybackPhase.stopped;
    return _loadError == null && _countdown == null && (isLoading || state.isStalled);
  }

  bool _isOver(PlaybackState state) =>
      state.item == null || state.phase == PlaybackPhase.failed || state.phase == PlaybackPhase.ended;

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
  final int seconds;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [
        Text(
          seconds > 0 ? t('up_next', {'seconds': seconds}) : t('next_episode'),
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
