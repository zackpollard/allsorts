import 'dart:math';

import '../constants.dart';
import '../library/library.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../playback/queue_player.dart';
import 'media_controls.dart';

/// The one way in for whoever wants something played or changed without touching a page: another device, the keys for
/// playing, headphones, the lock screen or a car. It works just the same while nobody sees the app.
class Entrance {
  const Entrance({required QueuePlayer player, required Library library}) : _player = player, _library = library;

  final QueuePlayer _player;
  final Library _library;

  /// Plays the titles with these [ids] from the one at [start] on, unless something else is asked for before the server
  /// has said what they are. Without [from], an audiobook goes on where it was left. Returns false when whoever is
  /// signed in may play none of them.
  Future<bool> play(List<String> ids, {int start = 0, Duration? from, TrackChoice tracks = const TrackChoice()}) async {
    final asked = _player.ask();
    // Whole libraries can be asked for.
    final (part, wanted) = takeAround(ids, start.clamp(0, max(0, ids.length - 1)));
    final items = await _library.getItems(part);
    if (asked != _player.asked.value) {
      return true;
    }

    if (items.isEmpty) {
      return false;
    }

    final found = {for (final item in items) item.id};
    final before = part.take(wanted).where(found.contains).length;
    await _player.playAll(items, start: min(before, items.length - 1), from: from, tracks: tracks);
    return true;
  }

  /// Puts titles behind what plays, or right after it when [isNext]. Where nothing plays, they do. Returns the same as
  /// [play].
  Future<bool> add(List<String> ids, {required bool isNext}) async {
    final asked = _player.asked.value;
    final items = await _library.getItems([...ids.take(queueLimit)]);
    if (items.isEmpty) {
      return false;
    }

    if (!_player.isIdle || _player.director != null) {
      isNext ? _player.queue.addNext(items) : _player.queue.add(items);
    } else if (asked == _player.asked.value) {
      await _player.playAll(items);
    }
    return true;
  }

  /// Does what a button for playing says. Where nothing plays there is nothing to change, but [ControlButton.stop]
  /// still calls off what was only asked for so far.
  Future<void> press(ControlRequest request) async {
    final isCallingOff = request is ControlPress && request.button == ControlButton.stop;
    if (_player.isIdle && !isCallingOff) {
      return;
    }

    _player.noteActivity();
    switch (request) {
      case ControlPress(:final button):
        await switch (button) {
          ControlButton.play => _player.unpause(),
          ControlButton.pause => _player.pause(),
          ControlButton.playPause => _player.togglePause(),
          ControlButton.stop => _player.stop(),
          ControlButton.next => _player.next(),
          ControlButton.previous => _player.previous(),
        };
      case ControlSkip(:final by):
        await _player.seekBy(by);
      case ControlSeek(:final to):
        await _player.seekTo(to);
      case ControlSpeed(:final speed):
        await _player.setSpeed(speed);
      case ControlVolume(:final volume):
        _player.setLevel((volume * PlaybackVolume.highest).round());
    }
  }
}
