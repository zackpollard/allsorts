import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/line_mouse.dart';
import '../../components/room.dart';
import '../../components/spoken_line.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player/timeline.dart';

/// Where another device is, and the way to another place there. It goes once the hand rests, because each
/// jump takes the device a moment.
class ControlTimeline extends StatefulWidget {
  const ControlTimeline({super.key, required this.remote, required this.focusNode});

  final RemotePlayer remote;
  final FocusNode focusNode;

  @override
  State<ControlTimeline> createState() => _ControlTimelineState();
}

class _ControlTimelineState extends State<ControlTimeline> {
  /// How much further each step goes while the key is held.
  static const _heldFactor = 3;

  /// Of the times beside the line. Larger ones would leave nothing of it on a phone.
  static const _mostGrowth = 1.3;

  late final Profile _profile = SessionScope.of(context).profile;
  late final Timer _refresh;
  Timer? _rest;
  Duration? _target;
  bool _hasFocus = false;

  RemotePlayer get _remote => widget.remote;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(playbackTick, (_) => _remote.isPlaying ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _refresh.cancel();
    _rest?.cancel();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left:
        _move(-1, isHeld: press.isRepeat);
      case RemoteKey.right:
        _move(1, isHeld: press.isRepeat);
      case RemoteKey.select when !press.isRepeat:
        _target == null ? unawaited(_remote.togglePause()) : _go();
      case _:
        return false;
    }
    return true;
  }

  Duration _stepOf(int direction) => direction < 0 ? -_profile.skipBackLength : _profile.skipForwardLength;

  Duration _placeAfter(Duration step) {
    final place = (_target ?? _remote.position) + step;
    final last = _remote.duration;
    return place.isNegative ? Duration.zero : (place > last ? last : place);
  }

  void _move(int direction, {bool isHeld = false}) {
    setState(() => _target = _placeAfter(_stepOf(direction) * (isHeld ? _heldFactor : 1)));
    _rest?.cancel();
    _rest = Timer(scrubDelay, _go);
  }

  void _hold(Duration place) {
    _rest?.cancel();
    setState(() => _target = place);
  }

  /// The page can be gone before the hand that holds the mark is.
  void _letGo() => mounted ? setState(() => _target = null) : null;

  void _go() {
    _rest?.cancel();
    final target = _target;
    setState(() => _target = null);
    if (target != null) {
      unawaited(_remote.seekTo(target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final position = _remote.position;
    final left = _remote.duration - (_target ?? position);
    // Under a thumb the line has all the room that the times leave, whatever they need. It stays as long while they change.
    final isInHand = Hands.of(context) != null && !Room.of(context).isAmple;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _mostGrowth);
    final longest = formatClock(_remote.duration);
    Widget time(String text, {required double width, bool isLeft = false}) => isInHand
        ? Stack(
            alignment: isLeft ? Alignment.centerRight : Alignment.centerLeft,
            children: [
              Visibility.maintain(
                visible: false,
                child: ExcludeSemantics(
                  child: Text(isLeft ? '-$longest' : longest, style: style, textScaler: scaler),
                ),
              ),
              Text(text, style: style, textScaler: scaler),
            ],
          )
        : SizedBox(
            width: width,
            child: Text(text, style: style, textAlign: isLeft ? TextAlign.right : null),
          );
    final span = TimelineSpan(end: _remote.duration);
    final areFingers = Hands.areFingers(context);
    final canSeek = _remote.playState.canSeek ?? false;
    final track = TimelineTrack(
      span: span,
      position: position,
      target: _target,
      hasFocus: _hasFocus,
      isForFingers: areFingers,
    );
    final line = Row(
      spacing: isInHand ? 12 : 18,
      children: [
        time(formatClock(_target ?? position), width: 74),
        Expanded(
          child: canSeek
              ? LineMouse(
                  // What someone takes hold of in one title is no place in the next.
                  key: ValueKey(_remote.item?.id),
                  describe: (_, spot) => (share: spot.share, child: LineLabel(formatClock(span.placeAt(spot.share)))),
                  onHold: (spot) => _hold(span.placeAt(spot.share)),
                  onDrop: _go,
                  onCancel: _letGo,
                  child: track,
                )
              : track,
        ),
        time(_remote.duration == Duration.zero ? '' : '-${formatClock(left)}', width: 82, isLeft: true),
      ],
    );
    return RemoteArea(
      focusNode: widget.focusNode,
      onPress: _onPress,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: areFingers ? _tell(line) : line,
    );
  }

  /// Someone who cannot see the line goes along it in steps.
  Widget _tell(Widget line) => SpokenLine(
    item: _remote.item,
    value: formatClock(_target ?? _remote.position),
    valueAfter: (direction) => formatClock(_placeAfter(_stepOf(direction))),
    onStep: _remote.playState.canSeek ?? false ? _move : null,
    child: line,
  );
}
