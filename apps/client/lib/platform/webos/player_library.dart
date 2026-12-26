import 'dart:async';
import 'dart:ffi';

import 'package:core/core.dart';

import '../../constants.dart';
import '../shared/c_library.dart';

/// What `films.cc` can be asked for, in the order that it knows them by.
enum FilmCall {
  /// Prepares a place for films in the window that the text names.
  take,

  /// Opens the address in the text.
  load,
  play,
  pause,

  /// Goes to so many milliseconds.
  seek,

  /// Plays so many thousandths as fast as normal.
  speed,

  /// Chooses the sound of this number.
  sound,

  /// Where it is, in milliseconds.
  position,
  unload,
}

/// Hears what [NativeFilms] have to say about the film in a [place]. It answers the question of that [number], with a [value] and
/// what it [took] the TV, or else says something by itself, as the JSON in [text]. A [text] in an answer says why it is a no.
typedef FilmTold = void Function(int place, int number, int value, Duration took, String? text);

/// The other end, in `films.cc`. A test puts something else in its place.
class NativeFilms {
  NativeFilms([DynamicLibrary? library]) : _library = library ?? DynamicLibrary.process();

  final DynamicLibrary _library;
  late final _ask = _library
      .lookupFunction<
        Void Function(Int32, Int32, Int32, Pointer<Uint8>, Pointer<Uint8>, Int64),
        void Function(int, int, int, Pointer<Uint8>, Pointer<Uint8>, int)
      >('everyfin_films_ask');

  void listen(FilmTold onTold) {
    final hear = NativeCallable<Void Function(Int32, Int32, Int64, Int64, Pointer<Uint8>)>.listener((
      int place,
      int number,
      int value,
      int took,
      Pointer<Uint8> text,
    ) {
      final copy = text == nullptr ? null : readText(text);
      release(text.cast());
      onTold(place, number, value, Duration(microseconds: took), copy);
    })..keepIsolateAlive = false;
    _library.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('everyfin_films_listen')(
      hear.nativeFunction.cast(),
    );
  }

  /// Comes back at once.
  void ask(int number, FilmCall call, {required int place, String text = '', String options = '', int value = 0}) =>
      withText(text, (text) => withText(options, (options) => _ask(number, call.index, place, text, options, value)));
}

/// The library said no.
class FilmRefusal extends PlayerException {
  const FilmRefusal(super.reason);
}

typedef _Question = ({FilmCall call, Completer<int> answer, Stopwatch watch});

/// How often a film was asked where it is, and the longest that took. That happens too often for a line each.
typedef _Asked = ({int count, Duration longest});

/// The TV's own library for films. It keeps each in one of five places. Nothing waits for it but whoever asked, and nobody
/// longer than for a while: it is somebody else's, and may think about something for a minute or forever.
class FilmLibrary {
  FilmLibrary(this._native, {required Logger logger}) : _logger = logger;

  static const _places = 5;

  /// What comes for a film that is to go and never was there.
  static const nothingThere = 1;

  /// What comes instead of a value where there is no such library.
  static const _missing = -2;

  /// These come many times a second. The first of them show what they look like on this TV.
  static final _frequent = RegExp(r'^\s*\{\s*"(?:currentTime|bufferRange|videoFrame)"');
  static const _shownFrequent = 4;

  final NativeFilms _native;
  final Logger _logger;
  late final void _hearing = _native.listen(_onTold);

  final _questions = <int, _Question>{};
  int _count = 0;

  /// Who hears of the film in a place.
  final _films = <int, void Function(String event)>{};

  /// The places whose film was told to go and has not gone yet, or not as far as anybody knows.
  final _leaving = <int, Completer<void>>{};
  final _asked = <int, _Asked>{};
  final _heard = <int, int>{};

  /// Whether every film that there was is gone.
  bool get isEmpty => _films.isEmpty && _leaving.isEmpty;

  /// A place for a film in the window of that name, and who hears of it. Throws [PlayerException].
  Future<int> take(String window, void Function(String event) onEvent) async {
    _hearing;
    final watch = Stopwatch()..start();
    var free = _findPlace();
    while (free == null) {
      await _waitForPlace(filmCloseLimit - watch.elapsed);
      free = _findPlace();
    }

    final place = free;
    _films[place] = onEvent;
    _heard[place] = 0;
    _asked[place] = (count: 0, longest: Duration.zero);
    try {
      await ask(FilmCall.take, place: place, text: window);
      return place;
    } on PlayerException {
      _films.remove(place);
      rethrow;
    }
  }

  int? _findPlace() => Iterable<int>.generate(
    _places,
  ).where((place) => !_films.containsKey(place) && !_leaving.containsKey(place)).firstOrNull;

  /// Until one of the films is gone. What the TV says is about a place and not about a film, so nobody else gets that while
  /// the last one may still say something.
  Future<void> _waitForPlace(Duration limit) async {
    const noRoom = PlayerException('The TV has no room for another film');
    if (_leaving.isEmpty) {
      throw noRoom;
    }

    await Future.any(_leaving.values.map((gone) => gone.future)).timeout(limit, onTimeout: () => throw noRoom);
  }

  /// Completes with what the TV answers. Throws a [FilmRefusal] when that is a no, and another [PlayerException] when it takes
  /// longer than the [limit].
  Future<int> ask(
    FilmCall call, {
    required int place,
    String text = '',
    String options = '',
    int value = 0,
    Duration limit = filmCallLimit,
  }) {
    final answer = Completer<int>();
    _questions[++_count] = (call: call, answer: answer, watch: Stopwatch()..start());
    _native.ask(_count, call, place: place, text: text, options: options, value: value);
    return answer.future.timeout(
      limit,
      onTimeout: () {
        _say(place, '${call.name} got no answer for ${limit.inMilliseconds} ms');
        throw const PlayerException('The TV does not answer');
      },
    );
  }

  /// Has the film in that place go, and waits until it is gone, but not longer than [filmCloseLimit]. Nobody hears of it any
  /// more. Its window has to stay until then, because a TV can freeze without it.
  Future<void> release(int place) async {
    if (_films.remove(place) == null) {
      return;
    }

    final watch = Stopwatch()..start();
    final gone = _leaving[place] = Completer();
    final (:count, :longest) = _asked[place]!;
    _say(place, 'was asked $count times where it is, for at most ${longest.inMilliseconds} ms');
    try {
      await ask(FilmCall.unload, place: place, limit: filmCloseLimit);
      await gone.future.timeout(filmCloseLimit - watch.elapsed);
      _say(place, 'is empty after ${watch.elapsedMilliseconds} ms');
    } on PlayerException {
      // It is noted already, and the film may still be there.
    } on TimeoutException {
      _say(place, 'does not say that it is empty after ${watch.elapsedMilliseconds} ms');
    }
  }

  void _onGone(int place) => _leaving.remove(place)?.complete();

  void _onTold(int place, int number, int value, Duration took, String? text) {
    if (number == 0) {
      return _onEvent(place, text!);
    }

    final (:call, :answer, :watch) = _questions.remove(number)!;
    _note(place, call, took: took, waited: watch.elapsed, refusal: text);
    if (call == FilmCall.unload && value == nothingThere) {
      _onGone(place);
    }
    if (text == null) {
      return answer.complete(value);
    }

    // Whoever asked may have given up.
    answer.future.ignore();
    final reason = withoutSecrets(text);
    answer.completeError(value == _missing ? PlayerMissing(reason) : FilmRefusal(reason));
  }

  void _note(int place, FilmCall call, {required Duration took, required Duration waited, String? refusal}) {
    if (call == FilmCall.position) {
      final (:count, :longest) = _asked[place]!;
      _asked[place] = (count: count + 1, longest: took > longest ? took : longest);
      if (took < slowCall) {
        return;
      }
    }

    final line = waited - took > slowCall ? ', and waited for its turn until ${waited.inMilliseconds} ms' : '';
    _say(place, '${call.name} took ${took.inMilliseconds} ms$line${refusal == null ? '' : ': no, $refusal'}');
  }

  void _onEvent(int place, String event) {
    final isFrequent = _frequent.hasMatch(event);
    if (!isFrequent || _heard.update(place, (count) => count + 1, ifAbsent: () => 1) <= _shownFrequent) {
      _say(place, 'says $event');
    }
    if (event.contains('"unloadCompleted"')) {
      _onGone(place);
    }
    _films[place]?.call(event);
  }

  /// What the TV says can have the address of the film in it, and with that what signs somebody in.
  void _say(int place, String what) => _logger.debug('Film $place ${withoutSecrets(what)}');
}
