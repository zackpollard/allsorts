import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/observe.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';

/// The time now, and when the video will be over.
class VideoClock extends StatefulWidget {
  const VideoClock({super.key, required this.playback});

  final Playback playback;

  @override
  State<VideoClock> createState() => _VideoClockState();
}

class _VideoClockState extends State<VideoClock> {
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    // The end moves away while the video is paused, when nothing else changes.
    _refresh = Timer.periodic(clockRefresh, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Observe(
    widget.playback.position,
    builder: (context, position) {
      final state = widget.playback.state.value;
      final now = ServicesScope.of(context).now();
      final left = state.isLive
          ? Duration.zero
          : TimelineSpan.of(widget.playback, now: SessionScope.of(context).liveTv.now()).end - position;
      return Text(
        [
          formatTime(now),
          if (left > Duration.zero) t('ends_at', {'time': formatTime(now.add(left * (1 / state.speed)))}),
        ].join('   '),
        style: TextStyles.label.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
      );
    },
  );
}
