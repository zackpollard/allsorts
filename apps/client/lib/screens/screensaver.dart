import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/artwork_image.dart';
import '../components/clock.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/shade.dart';
import '../constants.dart';
import '../format.dart';
import '../scope.dart';
import '../theme.dart';
import 'music/music_rest.dart';

/// Keeps the screen changing while nobody watches, so that nothing burns in.
class Screensaver extends StatelessWidget {
  const Screensaver({super.key, required this.session});

  final Session? session;

  @override
  Widget build(BuildContext context) {
    final preferences = ServicesScope.of(context).preferences;
    return ColoredBox(
      color: Palette.black,
      child: preferences.screensaver.value == ScreensaverKind.black
          ? const SizedBox.expand()
          : Stack(
              fit: StackFit.expand,
              children: [
                _buildShown(preferences),
                Shade(brightness: preferences.screensaverBrightness.value / 100),
              ],
            ),
    );
  }

  Widget _buildShown(DevicePreferences preferences) => switch (session) {
    null => const _MovingClock(),
    final Session session => SessionScope(
      session: session,
      // Whoever has music on wants to know what it is.
      child: ObserveAll([
        session.player.state,
        session.player.playback.state,
      ], builder: (context) => session.music.isOn ? const MusicRest() : _buildChosen(preferences, session)),
    ),
  };

  Widget _buildChosen(DevicePreferences preferences, Session session) =>
      preferences.screensaver.value == ScreensaverKind.pictures
      ? _Pictures(
          show: PictureShow(client: session.client, isForAllAges: preferences.isScreensaverForAllAges.value),
          stay: Duration(seconds: preferences.screensaverSeconds.value),
        )
      : const _MovingClock();
}

/// The time on black, somewhere else every minute.
class _MovingClock extends StatefulWidget {
  const _MovingClock();

  @override
  State<_MovingClock> createState() => _MovingClockState();
}

class _MovingClockState extends State<_MovingClock> {
  static const _margin = 0.85;

  final _random = Random();

  double _anywhere() => (_random.nextDouble() * 2 - 1) * _margin;

  @override
  Widget build(BuildContext context) => EveryMinute(
    builder: (context, now) => AnimatedSwitcher(
      duration: screensaverFade,
      child: Align(
        key: ValueKey(now.minute),
        alignment: Alignment(_anywhere(), _anywhere()),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(formatTime(now), style: TextStyles.clock),
            Text(formatDay(now), style: TextStyles.heading.copyWith(color: Palette.textMuted)),
          ],
        ),
      ),
    ),
  );
}

/// One title after another, with its name in a corner that keeps changing.
class _Pictures extends StatefulWidget {
  const _Pictures({required this.show, required this.stay});

  final PictureShow show;
  final Duration stay;

  @override
  State<_Pictures> createState() => _PicturesState();
}

class _PicturesState extends State<_Pictures> with SingleTickerProviderStateMixin {
  static const _corners = [
    AlignmentDirectional.bottomStart,
    AlignmentDirectional.topEnd,
    AlignmentDirectional.bottomEnd,
    AlignmentDirectional.topStart,
  ];

  /// After this many in a row without a picture the clock takes over, until one works again.
  static const _patience = 3;

  late final _fade = AnimationController(vsync: this, duration: screensaverFade)..addStatusListener(_onFade);
  Timer? _next;
  _Picture? _picture;
  _Picture? _last;
  int _count = 0;
  int _failures = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_change());
  }

  @override
  void dispose() {
    _next?.cancel();
    _fade.dispose();
    for (final picture in [_picture, _last]) {
      unawaited(picture?.image.evict());
    }
    super.dispose();
  }

  Future<void> _change() async {
    final picture = await _load();
    if (!mounted) {
      unawaited(picture?.image.evict());
      return;
    }

    setState(() {
      _failures = picture == null ? _failures + 1 : 0;
      if (picture != null) {
        _last = _picture;
        _picture = picture;
        _count++;
        _fade.forward(from: 0);
      }
    });
    _next = Timer(_untilNext, () => unawaited(_change()));
  }

  /// Goes past what cannot be shown quickly, but not without end.
  Duration get _untilNext => switch (_failures) {
    0 => widget.stay,
    < _patience => screensaverFade,
    _ => screensaverRetry,
  };

  /// Returns null when it did not work out.
  Future<_Picture?> _load() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final item = await widget.show.next();
      final artwork = item?.backdrop;
      if (artwork == null || !mounted) {
        return null;
      }

      final image = artworkProvider(context, artwork, MediaQuery.sizeOf(context).width, isKept: false);
      var isLoaded = true;
      await precacheImage(image, context, onError: (error, _) => isLoaded = false);
      return isLoaded ? _Picture(item!, image) : null;
    } on Exception catch (error) {
      logger.debug('No picture for the screensaver: $error');
      return null;
    }
  }

  /// Full-screen pictures are too big to keep.
  void _onFade(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      unawaited(_last?.image.evict());
      setState(() => _last = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture;
    if (_failures >= _patience) {
      return const _MovingClock();
    }

    if (picture == null) {
      return const SizedBox.expand();
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_last case final _Picture last) Image(image: last.image, fit: BoxFit.cover, excludeFromSemantics: true),
        Image(image: picture.image, fit: BoxFit.cover, opacity: _fade, excludeFromSemantics: true),
        FadeTransition(
          opacity: _fade,
          child: Align(
            key: ValueKey(_count),
            alignment: _corners[_count % _corners.length],
            child: _Caption(item: picture.item, side: _corners[_count % _corners.length].start),
          ),
        ),
      ],
    );
  }
}

class _Picture {
  const _Picture(this.item, this.image);

  final BaseItemDto item;
  final ImageProvider image;
}

class _Caption extends StatelessWidget {
  const _Caption({required this.item, required this.side});

  final BaseItemDto item;

  /// Negative for where lines start, positive for where they end.
  final double side;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(Room.of(context).margin),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: side < 0 ? CrossAxisAlignment.start : CrossAxisAlignment.end,
      children: [
        EveryMinute(builder: (context, now) => Text(formatTime(now), style: TextStyles.overPicture)),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            [?item.name, ?item.productionYear].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyles.overPicture.copyWith(fontSize: 18),
          ),
        ),
      ],
    ),
  );
}
