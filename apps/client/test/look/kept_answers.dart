import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:client/platform/platform.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../harness.dart';

/// Everything a test server said during one run, with the time that was. Later runs get the same again, so that only the
/// app itself can make their pictures differ. What nobody asked for in the first run still comes from the server.
class KeptAnswers {
  KeptAnswers._(this._file, {required this.time, required Map<String, List<Object?>>? kept})
    : _kept = kept ?? {},
      _isFirstRun = kept == null;

  factory KeptAnswers.open(File file) {
    if (!file.existsSync()) {
      return KeptAnswers._(file, time: DateTime.now(), kept: null);
    }

    final read = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return KeptAnswers._(
      file,
      time: DateTime.parse(read['time']! as String),
      kept: (read['answers']! as Map<String, Object?>).cast(),
    );
  }

  final File _file;

  /// When the first run began. It stays that time in every run.
  final DateTime time;

  /// By question. One that is asked again can get another answer than before.
  final Map<String, List<Object?>> _kept;
  final bool _isFirstRun;
  final _asked = <String, int>{};

  ApiTransport over(ApiTransport server) => _KeptTransport(this, server);

  PictureStore picturesOver(PictureStore pictures) => _KeptPictures(this, pictures);

  Future<Object?> _answer(String question, Future<Object?> Function() ask) async {
    final turn = _asked.update(question, (times) => times + 1, ifAbsent: () => 0);
    if (_isFirstRun) {
      final answer = await ask();
      (_kept[question] ??= []).add(answer);
      return answer;
    }

    if (_kept[question] case final List<Object?> answers) {
      return answers[min(turn, answers.length - 1)];
    }

    stdout.writeln('NOT KEPT $question');
    return ask();
  }

  void save() {
    if (_isFirstRun) {
      _file.writeAsStringSync(jsonEncode({'time': time.toIso8601String(), 'answers': _kept}));
    }
  }
}

class _KeptTransport implements ApiTransport {
  const _KeptTransport(this._answers, this._server);

  final KeptAnswers _answers;
  final ApiTransport _server;

  @override
  Future<ApiResponse> send(ApiRequest request) async {
    final answer = await _answers._answer('${request.method} ${request.uri}', () async {
      final response = await _server.send(request);
      return [response.statusCode, response.body, response.mimeType];
    });
    final [status, body, mimeType] = answer! as List<Object?>;
    return ApiResponse(status! as int, body, null, const {}, mimeType as String?);
  }
}

class _KeptPictures extends FakePictures {
  _KeptPictures(this._answers, this._server);

  final KeptAnswers _answers;
  final PictureStore _server;

  @override
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true}) async {
    final answer = await _answers._answer('PICTURE $uri', () async {
      try {
        return base64Encode(await _server.load(uri, serverId: serverId, isOutside: isOutside));
      } on NetworkImageLoadException {
        return null;
      }
    });
    return answer is String ? base64Decode(answer) : throw NetworkImageLoadException(statusCode: 404, uri: uri);
  }
}

/// Stands still at one time of day. How long something took it still knows.
class HeldClock extends FakeDeviceClock {
  HeldClock(this._time) : super(DateTime.now);

  final DateTime _time;

  @override
  DateTime now() => _time;
}
