import 'dart:math';
import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';
import '../remote_file.dart';
import 'pgs_reader.dart';

/// Subtitles made of pictures, wherever they come from.
abstract interface class PictureSubtitles {
  /// What is on screen. Null before the first one, and while it is not known yet.
  PgsCue? at(Duration moment);

  /// When something else has to be shown next. Null when nothing follows, or nothing is known.
  Duration? changeAfter(Duration moment);
}

/// Those that the server hands out as a file. That is large, so only what is near the place someone watches is read and
/// kept.
class PgsSubtitles implements PictureSubtitles {
  PgsSubtitles._(this._file, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final ByteSource _file;
  final DateTime Function() _now;

  /// Without gaps, in the order of time.
  final _cues = <PgsCue>[];
  PgsReader _reader = PgsReader();

  /// Where in the file reading goes on.
  int _next = 0;

  /// From here on it is known what to show.
  Duration _from = Duration.zero;

  /// Where someone last went that was far from what had been read.
  Duration _soughtTo = Duration.zero;
  bool _isReading = false;

  /// How often in a row reading failed, and when it may be tried again.
  int _failures = 0;
  DateTime? _restsUntil;

  /// Where the server has them.
  static String pathOf({required String itemId, required String sourceId, required int index}) =>
      '/Videos/$itemId/$sourceId/Subtitles/$index/Stream.pgssub';

  /// Throws [DamagedFile] when it holds something else, and [ApiException] when it cannot be fetched.
  static Future<PgsSubtitles> load(
    JellyfinClient client,
    FileReader files, {
    required String itemId,
    required String sourceId,
    required int index,
    DateTime Function()? now,
  }) async => open(
    await RemoteFile.open(
      files,
      () => client.resolve(pathOf(itemId: itemId, sourceId: sourceId, index: index)),
      client: client,
    ),
    now: now,
  );

  static Future<PgsSubtitles> open(ByteSource file, {DateTime Function()? now}) async {
    final start = await file.read(0, min(file.length, PgsReader.headerSize));
    if (!PgsReader.isSegment(start, 0)) {
      throw const DamagedFile('Not subtitles made of pictures');
    }

    return PgsSubtitles._(file, now: now);
  }

  bool get _isAtEnd => _next >= _file.length;

  /// Up to here it is known what to show, as long as there is more to read. In a broken file the time of the last one
  /// may be far off, which only shows once another one follows.
  Duration get _until => _cues.length < 2 ? _from : _cues[_cues.length - 2].start;

  @override
  PgsCue? at(Duration moment) => _isAtEnd || moment <= _until ? _find(moment) : null;

  PgsCue? _find(Duration moment) => _cues.reversed.where((cue) => cue.start <= moment).firstOrNull;

  @override
  Duration? changeAfter(Duration moment) => _cues.where((cue) => cue.start > moment).firstOrNull?.start;

  /// Reads one more piece of what is on screen around [moment]. Returns false when that is all there, or on its way.
  /// Whoever gets true asks again. A server that is away for a moment is tried again later. Throws as [load] does once
  /// that was no use.
  Future<bool> follow(Duration moment) async {
    final wanted = moment.isNegative ? Duration.zero : moment;
    final isResting = _restsUntil?.isAfter(_now()) ?? false;
    if (_isReading || isResting || !(_isFar(wanted) || _needsMore(wanted))) {
      return false;
    }

    _isReading = true;
    try {
      await (_isFar(wanted) ? _goTo(wanted) : _readOn());
      _failures = 0;
    } on Exception {
      _restsUntil = _now().add(retryDelay);
      if (++_failures >= pgsTries) {
        rethrow;
      }

      return false;
    } finally {
      _isReading = false;
    }
    _forgetBefore(wanted - pgsKept);
    return true;
  }

  /// Someone who went only a little ahead gets there by reading on.
  bool _isFar(Duration moment) =>
      moment < _from || (!_isAtEnd && moment > _until + pgsNear && moment > _soughtTo + pgsNear);

  bool _needsMore(Duration moment) {
    if (_isAtEnd || _until < moment) {
      return !_isAtEnd;
    }

    final waiting = _next - (_find(moment)?.offset ?? _next);
    return _until < moment + pgsAhead && waiting < pgsWaiting;
  }

  Future<void> _readOn() async {
    final end = min(_file.length, _next + fileBlockBytes);
    final cues = _reader.add(await _read(_next, end));
    _next = end;
    for (final cue in cues) {
      // In a broken file the time may jump. What comes later in it counts.
      while (_cues.isNotEmpty && _cues.last.start > cue.start) {
        _cues.removeLast();
      }
      _cues.add(cue);
    }
  }

  /// Finds the last place before [moment] where reading can begin, by looking into the middle of ever smaller parts.
  Future<void> _goTo(Duration moment) async {
    var low = 0;
    var from = Duration.zero;
    var high = _file.length;
    while (high - low > fileBlockBytes * 2) {
      final middle = (low + high) ~/ 2;
      final entry = await _findEntry(middle, high);
      if (entry != null && entry.start <= moment) {
        low = entry.offset;
        from = entry.start;
      } else {
        high = middle;
      }
    }
    _cues.clear();
    _reader = PgsReader(at: low);
    _next = low;
    _from = from;
    _soughtTo = moment;
  }

  Future<PgsCue?> _findEntry(int start, int end) async {
    final reader = PgsReader(at: start, isInStep: false);
    for (var at = start; at < end; at += fileBlockBytes) {
      final cues = reader.add(await _read(at, min(end, at + fileBlockBytes)));
      if (cues.where((cue) => cue.isEntry).firstOrNull case final PgsCue entry) {
        return entry;
      }
    }
    return null;
  }

  /// A file that is here as a whole answers at once, so the rest of the app has to get its turn some other way.
  Future<Uint8List> _read(int start, int end) async {
    await Future<void>.delayed(Duration.zero);
    return _file.read(start, end);
  }

  void _forgetBefore(Duration moment) {
    final kept = _find(moment);
    if (kept != null) {
      _cues.removeRange(0, _cues.indexOf(kept));
      _from = kept.start;
    }
  }
}
