import 'dart:convert';
import 'dart:ui';

import 'package:jellyfin_api/jellyfin_api.dart' show VideoRangeType;

import 'player_services.dart';

/// What an LG TV says about a film by itself, as far as we use it. The names in the JSON are those in LG's open video_player
/// (https://github.com/lg-flutter-webos/plugins) and media server (https://github.com/webosose/umediaserver).
sealed class FilmEvent {
  const FilmEvent();
}

/// It can begin.
class FilmLoaded extends FilmEvent {
  const FilmLoaded(this.name);

  /// By which other services of the TV know it.
  final String? name;
}

/// It has got to where it was told to jump.
class FilmJumped extends FilmEvent {
  const FilmJumped();
}

/// It stands still until enough of it has come, or goes on.
class FilmWait extends FilmEvent {
  const FilmWait({required this.isOver});

  final bool isOver;
}

/// Nothing more of it comes. What there is may take another moment to be seen.
class FilmEnded extends FilmEvent {
  const FilmEnded();
}

class FilmTime extends FilmEvent {
  const FilmTime(this.position);

  final Duration position;
}

/// What is in it.
class FilmContents extends FilmEvent {
  const FilmContents({required this.duration, required this.pictures, required this.sounds});

  final Duration duration;
  final int pictures;
  final int sounds;
}

class FilmPicture extends FilmEvent {
  const FilmPicture(this.size, {this.hdr});

  final Size size;

  /// What it is made in. Null for none, and where the TV does not say.
  final VideoRangeType? hdr;
}

/// How much is there beyond the place where it is. Null when that is all the rest.
class FilmBuffer extends FilmEvent {
  const FilmBuffer(this.ahead);

  final Duration? ahead;
}

class FilmProblem extends FilmEvent {
  const FilmProblem(this.code, this.text);

  final int code;

  /// In the words of the TV. Often there are none.
  final String text;

  FilmTrouble get trouble => _troubles[code] ?? FilmTrouble.failure;

  String get reason => ['${_words[code] ?? 'The TV stopped it'} ($code', if (text.isNotEmpty) ': $text', ')'].join();
}

/// What becomes of a film after a problem.
enum FilmTrouble {
  /// It plays on.
  none,

  /// It is where it was before the jump.
  jump,

  /// It is as fast as before.
  speed,

  /// The TV does not know what is in there.
  refusal,

  /// Something else has what decodes it now.
  decoderLoss,
  failure,
}

const _words = {
  200: 'The TV does not know this sound',
  201: 'The TV does not know this picture',
  202: 'There is nothing at this address',
  203: 'The TV finds neither picture nor sound',
  204: 'The TV does not know this kind of file',
  300: 'The connection to the server failed',
  301: 'The network is not safe enough for the TV',
  400: 'The server sent the TV elsewhere',
  401: 'The server has no such piece',
  402: 'The server is too busy',
  403: 'The server took too long',
  600: 'The TV gave the player to something else',
  601: 'The TV has no player to spare',
  602: 'The TV has no player to spare',
  700: 'The TV did not jump',
  701: 'The TV does not play that fast',
  1000: 'The player of the TV ended',
  61440: 'The TV could not play it',
  61456: 'The TV has no player to spare',
};

const _troubles = {
  // Of the subtitles in the file, which the app draws itself.
  210: FilmTrouble.none,
  // Its buffer is full, or low.
  61441: FilmTrouble.none,
  61442: FilmTrouble.none,
  200: FilmTrouble.refusal,
  201: FilmTrouble.refusal,
  203: FilmTrouble.refusal,
  204: FilmTrouble.refusal,
  600: FilmTrouble.decoderLoss,
  601: FilmTrouble.decoderLoss,
  602: FilmTrouble.decoderLoss,
  1000: FilmTrouble.decoderLoss,
  61456: FilmTrouble.decoderLoss,
  700: FilmTrouble.jump,
  701: FilmTrouble.speed,
};

/// Null for what is of no use here, and for what cannot be read.
FilmEvent? readFilmEvent(String json) {
  final Object? event;
  try {
    event = jsonDecode(json);
  } on FormatException {
    return null;
  }

  return switch (event) {
    {'loadCompleted': {'mediaId': final String name}} => FilmLoaded(name),
    {'loadCompleted': _} => const FilmLoaded(null),
    {'seekDone': _} => const FilmJumped(),
    {'bufferingStart': _} => const FilmWait(isOver: false),
    {'bufferingEnd': _} => const FilmWait(isOver: true),
    {'endOfStream': _} => const FilmEnded(),
    {'currentTime': {'currentTime': final num position} || final num position} => FilmTime(_milliseconds(position)),
    {'bufferRange': {'remainingTime': final num ahead}} => FilmBuffer(ahead < 0 ? null : _milliseconds(ahead)),
    {'sourceInfo': {'programInfo': [final Map<String, Object?> program, ...]}} => _readContents(program),
    {'videoInfo': {'width': final num width, 'height': final num height} && final Map<String, Object?> about}
        when width > 0 && height > 0 =>
      FilmPicture(Size(width.toDouble(), height.toDouble()), hdr: findHdr(about['hdrType']?.toString())),
    {'error': final Map<String, Object?> error} => FilmProblem(switch (error['errorCode']) {
      final num code => code.toInt(),
      _ => 0,
    }, '${error['errorText'] ?? ''}'),
    _ => null,
  };
}

/// Null for the first word of every TV, in which everything is 0.
FilmContents? _readContents(Map<String, Object?> program) {
  int count(String name) => switch (program[name]) {
    final num count => count.toInt(),
    _ => 0,
  };
  final (duration, pictures, sounds) = (count('duration'), count('numVideoTracks'), count('numAudioTracks'));
  if (duration == 0 && pictures == 0 && sounds == 0) {
    return null;
  }

  return FilmContents(
    duration: Duration(milliseconds: duration),
    pictures: pictures,
    sounds: sounds,
  );
}

Duration _milliseconds(num value) => Duration(milliseconds: value.toInt());
