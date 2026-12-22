import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

/// Whether loud songs are turned down, each by itself or as the album they are on.
enum Loudness { off, song, album }

/// How loud to play a song, from 0 to 1. The server says in decibels what is needed to make
/// everything equally loud. Players only turn down, so a song that is too quiet stays as it is.
double volumeOf(BaseItemDto song, Loudness loudness) {
  final gain = switch (loudness) {
    Loudness.off => null,
    Loudness.song => song.normalizationGain ?? song.albumNormalizationGain,
    Loudness.album => song.albumNormalizationGain ?? song.normalizationGain,
  };
  return gain == null ? 1 : min(1, pow(10, gain / 20).toDouble());
}
