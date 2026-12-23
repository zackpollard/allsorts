import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import '../c_library.dart';

/// What mpv tells without being asked.
sealed class MpvEvent {
  const MpvEvent();
}

/// The file with this [number] is next.
class MpvStarted extends MpvEvent {
  const MpvStarted(this.number);

  final int number;
}

enum MpvEnd {
  /// All of it was played, or no more of it came.
  reached,

  /// Someone asked for it.
  stopped,
  failed,

  /// It named other files instead of being one.
  redirected,
}

class MpvEnded extends MpvEvent {
  const MpvEnded(this.number, this.end, this.problem);

  final int number;
  final MpvEnd end;

  /// Only of one that failed.
  final MpvProblem? problem;
}

/// It has left for another place in the file.
class MpvJumped extends MpvEvent {
  const MpvJumped();
}

/// Picture and sound are there, at the start or after a jump.
class MpvLanded extends MpvEvent {
  const MpvLanded();
}

/// A property that is watched has another [value], or none.
class MpvChanged extends MpvEvent {
  const MpvChanged(this.name, this.value);

  final String name;
  final String? value;
}

class MpvSaid extends MpvEvent {
  const MpvSaid(this.part, this.text, {required this.isError});

  /// Which part of mpv says so.
  final String part;
  final String text;

  /// A warning otherwise.
  final bool isError;
}

class MpvProblem implements Exception {
  const MpvProblem(this.code, this.text);

  static const _nothingToPlay = -16;
  static const _unknownFormat = -17;
  static const _unsupported = -18;

  final int code;
  final String text;

  /// Whether it is about what is in the file, so that trying it again changes nothing.
  bool get isAboutFile => const {_nothingToPlay, _unknownFormat, _unsupported}.contains(code);

  @override
  String toString() => text;
}

/// What the libraries at hand were built with, by the names FFmpeg has for them.
typedef MpvAbilities = ({Set<String> codecs, Set<String> files});

typedef _Player = Pointer<Void>;
typedef _Text = Pointer<Uint8>;

final class _Event extends Struct {
  @Int()
  external int id;
  @Int()
  external int error;
  @Uint64()
  external int request;
  external Pointer<Void> data;
}

final class _Start extends Struct {
  @Int64()
  external int number;
}

final class _End extends Struct {
  @Int()
  external int reason;
  @Int()
  external int error;
  @Int64()
  external int number;
}

final class _Property extends Struct {
  external _Text name;
  @Int()
  external int format;
  external Pointer<Void> value;
}

final class _Message extends Struct {
  external _Text part;
  external _Text level;
  external _Text text;
}

/// The value is a number or an address, depending on the format.
final class _Node extends Struct {
  @Int64()
  external int value;
  @Int()
  external int format;
}

final class _Nodes extends Struct {
  @Int()
  external int count;
  external Pointer<_Node> values;
  external Pointer<_Text> names;
}

/// libmpv, as much of it as this app needs.
///
/// Nothing here waits for the player: it answers later, and until then the app goes on drawing.
class Mpv {
  Mpv._(this._library, this.address, this.abilities) {
    final request = _library.lookupFunction<Int Function(_Player, _Text), int Function(_Player, _Text)>(
      'mpv_request_log_messages',
    );
    withText('warn', (level) => request(_player, level));
    _library.lookupFunction<
      Void Function(_Player, Pointer<NativeFunction<Void Function(Pointer<Void>)>>, Pointer<Void>),
      void Function(_Player, Pointer<NativeFunction<Void Function(Pointer<Void>)>>, Pointer<Void>)
    >('mpv_set_wakeup_callback')(_player, _wake.nativeFunction, nullptr);
  }

  static const _none = 0, _said = 2, _gave = 3, _obeyed = 5, _started = 6, _ended = 7;
  static const _jumped = 20, _landed = 21, _changed = 22;

  /// The formats of a value.
  static const _asText = 1, _asMap = 8;

  static const _optionUnknown = -5;
  static const _ends = {0: MpvEnd.reached, 4: MpvEnd.failed, 5: MpvEnd.redirected};

  /// Loads the library that [find] names and starts a player. All of that happens beside the thread that draws, because it
  /// takes a moment. Options that this build of mpv does not have are left out: what they turn off is not there. Throws
  /// when there is no library, or when it does not start.
  static Future<Mpv> open(String Function() find, {required Map<String, String> options}) async {
    final (:path, :address, :codecs, :files) = await Isolate.run(() => _start(find(), options));
    return Mpv._(DynamicLibrary.open(path), address, (codecs: codecs, files: files));
  }

  static ({String path, int address, Set<String> codecs, Set<String> files}) _start(
    String path,
    Map<String, String> options,
  ) {
    final library = DynamicLibrary.open(path);
    final describe = library.lookupFunction<_Text Function(Int), _Text Function(int)>('mpv_error_string');
    final player = library.lookupFunction<_Player Function(), _Player Function()>('mpv_create')();
    if (player == nullptr) {
      throw const MpvProblem(0, 'mpv does not start, maybe because numbers are written with a comma');
    }

    void check(int result, String what) =>
        result < 0 ? throw MpvProblem(result, '$what: ${readText(describe(result))}') : null;

    final setOption = library.lookupFunction<Int Function(_Player, _Text, _Text), int Function(_Player, _Text, _Text)>(
      'mpv_set_option_string',
    );
    for (final MapEntry(key: name, :value) in options.entries) {
      final result = withText(name, (name) => withText(value, (value) => setOption(player, name, value)));
      if (result != _optionUnknown) {
        check(result, name);
      }
    }
    check(library.lookupFunction<Int Function(_Player), int Function(_Player)>('mpv_initialize')(player), 'Start');

    final get = library.lookupFunction<_Text Function(_Player, _Text), _Text Function(_Player, _Text)>(
      'mpv_get_property_string',
    );
    final free = library.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mpv_free');
    String read(String name) {
      final value = withText(name, (name) => get(player, name));
      final text = readText(value);
      free(value.cast());
      return text;
    }

    return (
      path: path,
      address: player.address,
      codecs: {
        for (final decoder in jsonDecode(read('decoder-list')) as List<Object?>)
          if (decoder case {'codec': final String codec}) codec,
      },
      files: {...read('demuxer-lavf-list').split(',')},
    );
  }

  final DynamicLibrary _library;

  /// Of the player, for whoever draws what it shows.
  final int address;
  final MpvAbilities abilities;

  /// Hears everything the player says by itself.
  void Function(MpvEvent event)? onEvent;

  late final _Player _player = Pointer.fromAddress(address);
  late final _wake = NativeCallable<Void Function(Pointer<Void>)>.listener((Pointer<Void> _) => _listen())
    ..keepIsolateAlive = false;
  late final _next = _library
      .lookupFunction<Pointer<_Event> Function(_Player, Double), Pointer<_Event> Function(_Player, double)>(
        'mpv_wait_event',
      );
  late final _command = _library
      .lookupFunction<Int Function(_Player, Uint64, Pointer<_Text>), int Function(_Player, int, Pointer<_Text>)>(
        'mpv_command_async',
      );
  late final _get = _library
      .lookupFunction<Int Function(_Player, Uint64, _Text, Int), int Function(_Player, int, _Text, int)>(
        'mpv_get_property_async',
      );
  late final _watch = _library
      .lookupFunction<Int Function(_Player, Uint64, _Text, Int), int Function(_Player, int, _Text, int)>(
        'mpv_observe_property',
      );
  late final _describe = _library.lookupFunction<_Text Function(Int), _Text Function(int)>('mpv_error_string');

  final _requests = <int, Completer<Object?>>{};
  int _lastRequest = 0;

  /// Throws an [MpvProblem] when the player does not do it.
  Future<void> command(List<String> words) => _send(words);

  Future<void> set(String name, Object value) => _send(['set', name, '$value']);

  /// Plays a file instead of what plays now, and completes with its number. The [options] are for this file only.
  Future<int> load(Uri uri, {required Map<String, String> options}) async => (await _send([
    'loadfile',
    '$uri',
    'replace',
    '-1',
    // With its length before it, a value may have anything in it.
    [for (final MapEntry(:key, :value) in options.entries) '$key=%${utf8.encode(value).length}%$value'].join(','),
  ]))!;

  Future<int?> _send(List<String> words) async =>
      await _ask((request) => withTexts(words, (words) => _command(_player, request, words))) as int?;

  /// Null when there is no such thing now.
  Future<String?> get(String name) async {
    try {
      return await _ask((request) => withText(name, (name) => _get(_player, request, name, _asText))) as String?;
    } on MpvProblem {
      return null;
    }
  }

  /// From now on, [onEvent] hears of every change.
  void watch(String name) => withText(name, (name) => _watch(_player, 0, name, _asText));

  Future<Object?> _ask(int Function(int request) send) {
    final request = ++_lastRequest;
    final answer = _requests[request] = Completer();
    final result = send(request);
    if (result < 0) {
      _requests.remove(request);
      answer.completeError(_problemOf(result));
    }
    return answer.future;
  }

  MpvProblem _problemOf(int code) => MpvProblem(code, readText(_describe(code)));

  /// After each answer, whoever waits for it comes first: what happens next may be about what they asked for.
  void _listen() {
    while (true) {
      final event = _next(_player, 0).ref;
      if (event.id == _none) {
        return;
      }

      if (_requests.remove(event.request) case final Completer<Object?> request) {
        _answer(request, event);
        return Timer.run(_listen);
      }

      if (_read(event) case final MpvEvent event) {
        onEvent?.call(event);
      }
    }
  }

  void _answer(Completer<Object?> request, _Event event) {
    if (event.error < 0) {
      return request.completeError(_problemOf(event.error));
    }

    request.complete(switch (event.id) {
      _gave => _readProperty(event.data.cast<_Property>().ref),
      _obeyed => _readNumber(event.data.cast<_Node>().ref),
      _ => null,
    });
  }

  MpvEvent? _read(_Event event) {
    switch (event.id) {
      case _started:
        return MpvStarted(event.data.cast<_Start>().ref.number);
      case _ended:
        final end = event.data.cast<_End>().ref;
        return MpvEnded(end.number, _ends[end.reason] ?? MpvEnd.stopped, end.error < 0 ? _problemOf(end.error) : null);
      case _jumped:
        return const MpvJumped();
      case _landed:
        return const MpvLanded();
      case _changed:
        final property = event.data.cast<_Property>().ref;
        return MpvChanged(readText(property.name), _readProperty(property));
      case _said:
        final message = event.data.cast<_Message>().ref;
        return MpvSaid(
          readText(message.part),
          readText(message.text).trim(),
          isError: readText(message.level) != 'warn',
        );
    }
    return null;
  }

  static String? _readProperty(_Property property) =>
      property.format == _asText ? readText(property.value.cast<_Text>().value) : null;

  /// The number of the file, which is the only thing a command answers with here.
  static int? _readNumber(_Node node) {
    if (node.format != _asMap) {
      return null;
    }

    final nodes = Pointer<_Nodes>.fromAddress(node.value).ref;
    return [
      for (var index = 0; index < nodes.count; index++)
        if (readText(nodes.names[index]) == 'playlist_entry_id') (nodes.values + index).ref.value,
    ].firstOrNull;
  }
}
