import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../music/media_entry.dart';
import '../music/music_player.dart';
import '../playback/play_queue.dart';
import '../playback/playback.dart';
import '../playback/player.dart';
import '../playback/queue_player.dart';
import 'media_controls.dart';

/// The one way in for whoever wants something played or changed without touching a page: another device, the keys for
/// playing, headphones, the lock screen or a car. It works just the same while nobody sees the app.
class Entrance {
  const Entrance({required QueuePlayer player, required MusicPlayer music, required Library library})
    : _player = player,
      _music = music,
      _library = library;

  final QueuePlayer _player;
  final MusicPlayer _music;
  final Library _library;

  /// Plays what [find] comes up with, unless something else is asked for before that. Returns false when there is nothing
  /// in it for whoever is signed in.
  Future<bool> play(Future<MediaPlay> Function() find, {TrackChoice tracks = const TrackChoice()}) async {
    final asked = _player.ask();
    final MediaPlay(:items, :start, :parts, :from, :isShuffled) = await find();
    if (asked != _player.asked.value) {
      return true;
    }

    if (items.isEmpty) {
      return false;
    }

    await _player.playAll(items, start: start, parts: parts, from: from, tracks: tracks, isShuffled: isShuffled);
    return true;
  }

  /// The same with the titles that have these [ids], from the one at [start] on.
  Future<bool> playTitles(
    List<String> ids, {
    int start = 0,
    Duration? from,
    TrackChoice tracks = const TrackChoice(),
  }) => play(tracks: tracks, () async {
    // Whole libraries can be asked for.
    final (part, wanted) = takeAround(ids, start.clamp(0, max(0, ids.length - 1)));
    final items = await _library.getItems(part);
    final found = {for (final item in items) item.id};
    final before = part.take(wanted).where(found.contains).length;
    return MediaPlay(items, start: min(before, max(0, items.length - 1)), from: from);
  });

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
          ControlButton.favorite => _music.toggleFavorite(),
          ControlButton.shuffle => _toggleShuffle(),
          ControlButton.repeat => _changeRepeat(),
        };
      case ControlSkip(:final by):
        await _player.seekBy(by);
      case ControlSeek(:final to):
        await _player.seekTo(to);
      case ControlEntry(:final id):
        await _player.goTo(_player.queue.state.value.entries.where((entry) => entry.id == id).firstOrNull);
      case ControlSpeed(:final speed):
        await _player.setSpeed(speed);
      case ControlVolume(:final volume):
        _player.setLevel((volume * PlaybackVolume.highest).round());
      case ControlVolumeStep(:final isLouder):
        _player.setLevel(_player.playback.volume.value.level + (isLouder ? volumeStep : -volumeStep));
      case ControlMute(:final isMuted):
        isMuted == _player.playback.volume.value.isMuted ? null : _player.toggleMute();
    }
  }

  Future<void> _changeRepeat() async => _player.queue.setRepeat(_player.queue.state.value.repeat.after);

  Future<void> _toggleShuffle() async => _player.queue.setOrder(
    _player.queue.state.value.order == PlaybackOrder.shuffle ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle,
  );
}
