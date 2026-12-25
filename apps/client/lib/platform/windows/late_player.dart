import 'package:core/core.dart';
import 'package:flutter/foundation.dart';

import '../shared/mpv/mpv_player.dart';

/// mpv as the player, which nobody waits for before there is something to play. Windows has its virus scanner look at each
/// of the libraries at every start of the app, and that can take longer than all the rest until the first page.
class LatePlayer implements VideoPlayer {
  LatePlayer(this._load);

  final Future<MpvPlayer?> Function() _load;
  late final _loading = _load().then((player) {
    player?.sound.isThere.listen((isThere) => hasSoundOutput.value = isThere);
    return _loaded.value = player;
  });
  final _loaded = ValueNotifier<MpvPlayer?>(null);
  PictureShape _shape = PictureShape.fit;

  /// True for as long as nobody has looked.
  final hasSoundOutput = Observable(true);

  /// Null until then, and where there is none that works.
  ValueListenable<MpvPlayer?> get loaded => _loaded;

  Future<void> load() => _loading;

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async {
    final player = await _loading;
    if (player == null) {
      throw const PlayerMissing();
    }

    player.setPictureShape(_shape);
    return player.open(uri, isGrowing: isGrowing, picture: picture, hasSound: hasSound, isSoundAlone: isSoundAlone);
  }

  @override
  void setPictureShape(PictureShape shape) {
    _shape = shape;
    _loaded.value?.setPictureShape(shape);
  }

  @override
  void rest() => _loaded.value?.rest();

  @override
  void expect(NextSong? next) => _loaded.value?.expect(next);
}
