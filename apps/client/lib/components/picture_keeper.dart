import 'dart:async';

import 'package:flutter/widgets.dart';

import 'server_picture.dart';

/// Why there is no picture to show.
enum PictureProblem {
  /// It is missing, or of a kind this device cannot show.
  broken,

  /// It may come later.
  serverAway,
}

/// Keeps a few large pictures ready, and gives the rest back at once: one that fills the screen takes
/// 8 MB of a TV's memory.
class PictureKeeper {
  final _kept = <ImageProvider>{};
  final _sizes = <ImageProvider, Size>{};
  final _limits = <ImageProvider, Timer>{};

  /// Null until the picture is loaded.
  Size? getSize(ImageProvider picture) => _sizes[picture];

  /// Sees to it that [picture] is given back in the end.
  void keep(ImageProvider picture) => _kept.add(picture);

  /// Returns what went wrong, or null when there is something to show. After [limit] the server is taken for
  /// away.
  Future<PictureProblem?> load(BuildContext context, ImageProvider picture, {Duration? limit}) {
    keep(picture);
    _limits.remove(picture)?.cancel();
    // There may not have been room for it.
    if (PaintingBinding.instance.imageCache.statusForKey(picture).untracked) {
      _sizes.remove(picture);
    }
    final result = Completer<PictureProblem?>();
    final timer = limit == null
        ? null
        : _limits[picture] = Timer(limit, () {
            // The next try has to ask anew, rather than wait for the same answer.
            drop(picture);
            result.complete(PictureProblem.serverAway);
          });
    unawaited(
      _load(context, picture).then((problem) {
        timer?.cancel();
        if (!result.isCompleted) {
          result.complete(problem);
        }
      }),
    );
    return result.future;
  }

  /// For when the app is seen again. What no page showed had to make room, see `Running`.
  void renew(BuildContext context) {
    for (final picture in _kept) {
      unawaited(_load(context, picture));
    }
  }

  Future<PictureProblem?> _load(BuildContext context, ImageProvider picture) async {
    PictureProblem? problem;
    await precacheImage(
      picture,
      context,
      onError: (error, _) => problem = isOutage(error) ? PictureProblem.serverAway : PictureProblem.broken,
    );
    if (problem == null && _kept.contains(picture)) {
      _measure(picture);
    }
    return problem;
  }

  /// Gives back every picture but the [wanted] ones.
  void keepOnly(Set<ImageProvider> wanted) => _kept.difference(wanted).forEach(drop);

  void drop(ImageProvider picture) {
    _kept.remove(picture);
    _sizes.remove(picture);
    _limits.remove(picture)?.cancel();
    PaintingBinding.instance.imageCache.evict(picture);
  }

  void dispose() => keepOnly(const {});

  /// It was just loaded, so the answer comes at once.
  void _measure(ImageProvider picture) {
    final stream = picture.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      _sizes[picture] = Size(info.image.width.toDouble(), info.image.height.toDouble());
      info.dispose();
      stream.removeListener(listener);
    }, onError: (_, _) {});
    stream.addListener(listener);
  }
}
