import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/profile.dart';
import '../constants.dart';
import '../observable.dart';
import 'playback.dart';
import 'queue_player.dart';
import 'viewing_settings.dart';

/// Moves a mark along the timeline, and the video only once someone has found the place they want.
class Scrubber {
  Scrubber({required QueuePlayer player, required Profile profile}) : _player = player, _profile = profile;

  final QueuePlayer _player;
  final Profile _profile;

  /// Where the mark is. Null while it is not being moved.
  final target = Observable<Duration?>(null);
  Timer? _settling;

  /// Whether the mark is at the end of a video that is still coming in. That end moves on while the hand rests.
  bool get isAtLive => _isAtLive && target.value != null;
  bool _isAtLive = false;
  String? _itemId;
  int _repeats = 0;

  /// Goes one way, 1 or -1. Holding the key covers ground faster and faster.
  void move(int direction, {bool isRepeat = false}) {
    final playback = _player.playback;
    final PlaybackState(:duration, :isGrowing) = playback.state.value;
    final skip = direction > 0 ? _profile.skipForwardLength : _profile.skipBackLength;
    if (!_player.canSeek) {
      return;
    }

    if (duration == Duration.zero && !isGrowing) {
      unawaited(_player.seekBy(skip * direction));
      return;
    }

    _repeats = isRepeat ? _repeats + 1 : 0;
    final length = isGrowing ? playback.reach.value : duration;
    final last = playback.isComingIn ? length : length - scrubMargin;
    final from = target.value ?? playback.position.value;
    final place = from + (isRepeat ? _speedUp(skip, length) : skip) * direction;
    _isAtLive = playback.isComingIn && direction > 0 && last - place <= liveLag;
    _mark(_isAtLive ? last : _clamp(place, last), delay: isRepeat ? heldScrubDelay : _rest);
  }

  /// Goes to where the next chapter starts, or with -1 this one, and then the one before.
  void moveToChapter(int direction) {
    final from = target.value ?? _player.playback.position.value;
    final chapters = _player.chapters.value;
    if (!_player.canSeek || chapters.length < 2) {
      return;
    }

    final margin = target.value == null ? restartLimit : Duration.zero;
    final place = direction > 0
        ? chapters.where((chapter) => chapter.start > from).firstOrNull?.start
        : chapters.where((chapter) => chapter.start < from - margin).lastOrNull?.start ?? Duration.zero;
    if (place != null) {
      _isAtLive = false;
      _mark(place, delay: _rest);
    }
  }

  Duration get _rest => _player.playback.state.value.method == PlayMethod.directPlay ? fileScrubDelay : scrubDelay;

  void _mark(Duration place, {required Duration delay}) {
    final playback = _player.playback;
    _itemId = playback.state.value.item?.id;
    target.value = playback.landingFor(place);
    _settling?.cancel();
    _settling = Timer(delay, confirm);
  }

  /// Goes to the mark without waiting for the hand to rest.
  void confirm() {
    final place = target.value;
    final playback = _player.playback;
    final isLive = isAtLive;
    cancel();
    // The next video may have started meanwhile.
    if (place == null || playback.state.value.item?.id != _itemId) {
      return;
    }

    if (!isLive) {
      unawaited(_player.seekTo(place));
    } else if (playback.isBehind) {
      unawaited(_player.catchUp());
    }
  }

  void cancel() {
    _settling?.cancel();
    target.value = null;
  }

  /// Never so fast that a short video is over in a blink.
  Duration _speedUp(Duration skip, Duration duration) {
    final fast = skip * (1 << (_repeats ~/ repeatsPerScrubStep).clamp(0, scrubDoublings));
    final limit = duration ~/ fewestScrubSteps;
    return fast < limit ? fast : limit;
  }

  Duration _clamp(Duration place, Duration last) {
    if (place > last) {
      return last.isNegative ? Duration.zero : last;
    }

    return place.isNegative ? Duration.zero : place;
  }
}
