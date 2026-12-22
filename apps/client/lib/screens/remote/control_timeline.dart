import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../constants.dart';
import '../../format.dart';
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
        _move(-_profile.skipBackLength, press);
      case RemoteKey.right:
        _move(_profile.skipForwardLength, press);
      case RemoteKey.select when !press.isRepeat:
        _target == null ? unawaited(_remote.togglePause()) : _go();
      case _:
        return false;
    }
    return true;
  }

  void _move(Duration step, RemotePress press) {
    final place = (_target ?? _remote.position) + step * (press.isRepeat ? _heldFactor : 1);
    final last = _remote.duration;
    setState(() => _target = place.isNegative ? Duration.zero : (place > last ? last : place));
    _rest?.cancel();
    _rest = Timer(scrubDelay, _go);
  }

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
    return RemoteArea(
      focusNode: widget.focusNode,
      onPress: _onPress,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: Row(
        spacing: 18,
        children: [
          SizedBox(width: 74, child: Text(formatClock(_target ?? position), style: style)),
          Expanded(
            child: TimelineTrack(
              span: TimelineSpan(end: _remote.duration),
              position: position,
              target: _target,
              hasFocus: _hasFocus,
            ),
          ),
          SizedBox(
            width: 82,
            child: Text(
              _remote.duration == Duration.zero ? '' : '-${formatClock(left)}',
              style: style,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}
