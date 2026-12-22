import 'package:flutter/widgets.dart';

/// Glyphs of the bundled icon font, without importing Material itself.
abstract final class AppIcons {
  static const play = IconData(0xe4cb, fontFamily: _family);
  static const pause = IconData(0xe47c, fontFamily: _family);
  static const replay = IconData(0xe523, fontFamily: _family);
  static const check = IconData(0xe156, fontFamily: _family);
  static const watched = IconData(0xe159, fontFamily: _family);
  static const favorite = IconData(0xe25b, fontFamily: _family);
  static const favoriteBorder = IconData(0xe25c, fontFamily: _family);
  static const search = IconData(0xe567, fontFamily: _family);
  static const settings = IconData(0xe57f, fontFamily: _family);
  static const subtitles = IconData(0xe619, fontFamily: _family);
  static const audio = IconData(0xe0b6, fontFamily: _family);
  static const next = IconData(0xe5bd, fontFamily: _family);
  static const quality = IconData(0xe30f, fontFamily: _family);
  static const person = IconData(0xe491, fontFamily: _family);
  static const add = IconData(0xe047, fontFamily: _family);
  static const server = IconData(0xe1e5, fontFamily: _family);
  static const error = IconData(0xe238, fontFamily: _family);
  static const star = IconData(0xe5f9, fontFamily: _family);
  static const movie = IconData(0xe40d, fontFamily: _family);
  static const folder = IconData(0xe2a3, fontFamily: _family);
  static const signOut = IconData(0xe3b3, fontFamily: _family);

  static const _family = 'MaterialIcons';
}
