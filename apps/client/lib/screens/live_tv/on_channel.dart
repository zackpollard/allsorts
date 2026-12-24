import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/item_card.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../scope.dart';
import '../../theme.dart';

/// What is on a channel at the time that its picture is from.
class ChannelMoment {
  const ChannelMoment({required this.channel, required this.time, required this.now, required this.next});

  final BaseItemDto channel;
  final DateTime time;
  final GuideCell now;
  final Programme? next;

  Programme? get programme => now.programme;

  ProgrammeTimes? get times => switch (programme) {
    final Programme programme => (start: programme.start.toLocal(), end: programme.end.toLocal()),
    null => null,
  };
}

/// Builds what says which channel is on the screen and what is on there, and asks the server for that. Goes along with
/// the mark while someone moves it.
class OnChannel extends StatefulWidget {
  const OnChannel({super.key, required this.scrubber, required this.builder});

  final Scrubber scrubber;
  final Widget Function(BuildContext context, ChannelMoment moment) builder;

  @override
  State<OnChannel> createState() => _OnChannelState();
}

class _OnChannelState extends State<OnChannel> {
  late final Session _session = SessionScope.of(context);
  late final LiveWatch _watch = _session.watch;
  late final Guide _guide = _session.guide;
  late final List<void Function()> _stops;
  late final Timer _clock;

  /// The time that belongs to what is on the screen, or to the mark while it is being moved.
  DateTime get _time => switch (widget.scrubber.target.value) {
    final Duration target => _watch.timeOf(target),
    null => _watch.shownAt,
  };

  @override
  void initState() {
    super.initState();
    _stops = [
      _watch.channel.listen((_) => _refresh()),
      _guide.revision.listen((_) => _refresh()),
      widget.scrubber.target.listen((_) => _refresh()),
    ];
    _clock = Timer.periodic(guideTick, (_) => _refresh());
    _load();
  }

  @override
  void dispose() {
    _clock.cancel();
    for (final stop in _stops) {
      stop();
    }
    super.dispose();
  }

  void _refresh() {
    setState(() {});
    _load();
  }

  void _load() {
    if (_watch.channel.value case final BaseItemDto channel) {
      unawaited(_guide.loadNext([channel.id!], _time));
    }
  }

  @override
  Widget build(BuildContext context) {
    final channel = _watch.channel.value;
    if (channel == null) {
      return const SizedBox();
    }

    final time = _time;
    final (:now, :next) = _guide.lookAt(channel.id!, time);
    return widget.builder(context, ChannelMoment(channel: channel, time: time, now: now, next: next));
  }
}

/// How far the programme is, where there is nothing to move along.
class ProgrammeLine extends StatelessWidget {
  const ProgrammeLine({super.key, required this.programme, required this.time});

  final Programme programme;
  final DateTime time;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 18,
    children: [
      Text(formatTime(programme.start.toLocal()), style: TextStyles.label),
      Expanded(child: ProgressLine(progress: programme.progressAt(time), height: 7)),
      Text(formatTime(programme.end.toLocal()), style: TextStyles.label),
    ],
  );
}
