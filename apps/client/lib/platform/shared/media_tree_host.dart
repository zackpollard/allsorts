import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../media_words.dart';
import '../platform.dart';

/// Lets the program around the app show the [MediaTree] in a car, see `Shelves.kt`.
class SystemTreeHost implements MediaTreeHost {
  static const _channel = MethodChannel('client/media_tree');

  @override
  void answer(MediaTreeAnswers answers) => _channel.setMethodCallHandler((call) async {
    try {
      return await _answer(answers, call.method, call.arguments);
    } on MediaException catch (error) {
      throw PlatformException(code: error.problem.name, message: describeMediaProblem(error.problem));
    }
  });

  @override
  Future<void> renew(String? id) => _channel.invokeMethod('renew', id);

  static Future<Object?> _answer(MediaTreeAnswers answers, String what, Object? how) async {
    switch (what) {
      case 'open':
        return [...(await answers.open(how as String?)).map(_describe)];
      case 'search':
        return [...(await answers.search(how! as String)).map(_describe)];
      case 'play':
        await answers.play(how! as String);
      case 'playWish':
        await answers.playWish(_readWish(how! as Map<Object?, Object?>));
      case 'picture':
        final picture = readPictureName(how! as String);
        return picture == null ? null : await answers.loadPicture(picture);
      default:
        throw MissingPluginException(what);
    }
    return null;
  }

  static Map<String, Object?> _describe(MediaEntry entry) => {
    'id': entry.id,
    'title': entry.title,
    'detail': entry.detail,
    // What goes on is known by its picture, and a mix is another one each time.
    'sign': entry.picture == null || entry.word == MediaWord.mix ? entry.word?.name : null,
    'picture': namePicture(entry.picture),
    'heading': entry.heading,
    'opens': entry.opens,
    'isTile': entry.isTile,
    'progress': entry.progress,
  };

  static MediaWish _readWish(Map<Object?, Object?> said) => MediaWish(
    words: said['words'] as String? ?? '',
    song: said['song'] as String?,
    album: said['album'] as String?,
    artist: said['artist'] as String?,
    playlist: said['playlist'] as String?,
    genre: said['genre'] as String?,
  );
}

final _pictureName = RegExp(r'^([0-9A-Za-z-]+)\.([A-Za-z]+)\.([0-9A-Za-z]+)(?:\.(\d+))?$');

/// What a car calls a picture. It says nothing about the server, and can be nothing but a picture there. Null for one
/// that cannot be written like that.
String? namePicture(Artwork? picture) {
  if (picture == null) {
    return null;
  }

  final Artwork(:itemId, :type, :tag, :index) = picture;
  final name = [itemId, type.value, tag, ?index].join('.');
  return _pictureName.hasMatch(name) ? name : null;
}

/// Null for anything that [namePicture] never said.
Artwork? readPictureName(String name) => switch (_pictureName.firstMatch(name)) {
  final RegExpMatch parts => Artwork(
    itemId: parts[1]!,
    type: ImageType(parts[2]!),
    tag: parts[3]!,
    index: int.tryParse(parts[4] ?? ''),
  ),
  null => null,
};
