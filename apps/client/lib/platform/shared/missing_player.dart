import 'package:core/core.dart';

/// Stands where the player of a platform will be.
class MissingPlayer implements VideoPlayer {
  const MissingPlayer();

  @override
  Future<PlayerSession> open(
    Uri uri, {
    bool isGrowing = false,
    ExpectedPicture? picture,
    bool hasSound = false,
    bool isSoundAlone = false,
  }) async => throw const PlayerMissing();

  @override
  void setPictureShape(PictureShape shape) {}

  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}
}
