import 'dart:async';

import '../accounts/profile.dart';
import '../constants.dart';
import '../observable.dart';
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
  String? _itemId;
  int _repeats = 0;

  /// Goes one way, 1 or -1. Holding the key covers ground faster and faster.
  void move(int direction, {bool isRepeat = false}) {
    final playing = _player.playback.state.value;
    final duration = playing.duration;
    final skip = direction > 0 ? _profile.skipForwardLength : _profile.skipBackLength;
    if (duration == Duration.zero) {
      unawaited(_player.seekBy(skip * direction));
      return;
    }

    _repeats = isRepeat ? _repeats + 1 : 0;
    _itemId = playing.item?.id;
    final from = target.value ?? _player.playback.position.value;
    target.value = _clamp(from + (isRepeat ? _speedUp(skip, duration) : skip) * direction, duration);
    _settling?.cancel();
    _settling = Timer(isRepeat ? heldScrubDelay : scrubDelay, confirm);
  }

  /// Goes to the mark without waiting for the hand to rest.
  void confirm() {
    final place = target.value;
    // The next video may have started meanwhile.
    if (place != null && _player.playback.state.value.item?.id == _itemId) {
      unawaited(_player.seekTo(place));
    }
    cancel();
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

  Duration _clamp(Duration place, Duration duration) {
    final last = duration - scrubMargin;
    if (place > last) {
      return last.isNegative ? Duration.zero : last;
    }

    return place.isNegative ? Duration.zero : place;
  }
}
