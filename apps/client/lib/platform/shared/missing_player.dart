import 'package:core/core.dart';

/// Stands where the player of a platform will be.
class MissingPlayer implements VideoPlayer {
  const MissingPlayer();

  @override
  Future<PlayerSession> open(Uri uri, {bool isGrowing = false, ExpectedPicture? picture}) async =>
      throw const PlayerMissing();

  @override
  void setPictureShape(PictureShape shape) {}
}
