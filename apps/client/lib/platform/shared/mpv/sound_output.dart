import 'dart:async';
import 'dart:convert';

import 'package:core/core.dart';

import 'mpv.dart';

/// Whether mpv has anywhere to send the sound. Without that it plays on in silence, and is told to look again once there
/// is something new.
class SoundOutput {
  /// Asks [find] now and then for the names of all there is to hear sound with, where mpv does not notice that by itself.
  SoundOutput(this._mpv, {Future<Set<String>> Function()? find}) : _find = find;

  static const _current = 'current-ao', _all = 'audio-device-list';

  /// Lets the sound pass by at its pace.
  static const _nothing = 'null';

  /// What PulseAudio and PipeWire put in the place of the last loudspeaker. From there they move the sound themselves.
  static const _placeholder = '/auto_null"';

  static const _interval = Duration(seconds: 2);

  /// Told to look again when it has read all of the sound, mpv waits for more of it and never ends.
  static const _tooLate = 5.0;

  final Mpv _mpv;
  final Future<Set<String>> Function()? _find;

  /// False from when a video finds nothing until there is something.
  final isThere = Observable(true);

  /// Null while nothing plays.
  String? _name;
  bool _hasPlaceholder = false;
  Timer? _search;

  /// What there was when mpv last looked.
  Set<String> _known = const {};
  bool _hasNews = false;

  bool get isSearching => _search != null;

  /// mpv asks the sound service for all it has, so this is not done before there is something to play.
  void watch() => const [_current, _all].forEach(_mpv.watch);

  void onChange(MpvChanged change) {
    switch (change) {
      case MpvChanged(name: _current, :final value):
        _name = value;
        _name == _nothing ? unawaited(_startSearch()) : _endSearch();
      case MpvChanged(name: _all, :final value):
        _hasPlaceholder = value?.contains(_placeholder) ?? false;
        _hasNews = isSearching;
      case _:
        return;
    }
    if (_name != null) {
      isThere.value = _name != _nothing && !_hasPlaceholder;
    }
  }

  Future<void> _startSearch() async {
    if (isSearching) {
      return;
    }

    _hasNews = false;
    _search = Timer.periodic(_interval, (_) => unawaited(_look()));
    _known = await _find?.call() ?? const {};
  }

  void _endSearch() {
    _search?.cancel();
    _search = null;
  }

  Future<void> _look() async {
    final found = await _find?.call() ?? const {};
    _hasNews |= found.difference(_known).isNotEmpty;
    _known = found;
    if (!_hasNews) {
      return;
    }

    final isEnding = await _isEnding();
    if (isSearching && !isEnding) {
      _hasNews = false;
      _mpv.command(const ['ao-reload']).ignore();
    }
  }

  /// A channel never has more than the next few seconds, so it also counts whether the end has come in.
  Future<bool> _isEnding() async {
    final [left, loaded] = await ['playtime-remaining', 'demuxer-cache-state'].map(_mpv.get).wait;
    return (double.tryParse(left ?? '') ?? double.infinity) <= _tooLate &&
        (jsonDecode(loaded ?? '{}') as Map<String, Object?>)['eof'] == true;
  }
}
