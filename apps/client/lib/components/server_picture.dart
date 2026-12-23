import 'dart:async';
import 'dart:io';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../dev/timing.dart';
import '../scope.dart';
import '../theme.dart';

/// Whether a picture may come later. Anything else would only fail in the same way again.
bool isOutage(Object error) => switch (error) {
  NetworkImageLoadException(:final statusCode) => statusCode >= HttpStatus.badGateway,
  _ => error is IOException || error is ServerUnreachable,
};

/// A picture from the server, or [fallback] while there is none. One that failed because the server could not be
/// reached is asked for again once it can be.
class ServerPicture extends StatefulWidget {
  const ServerPicture({
    super.key,
    required this.image,
    required this.fit,
    required this.fallback,
    this.alignment = Alignment.center,
    this.label,
    this.isCard = false,
  });

  final ImageProvider image;
  final BoxFit fit;
  final Widget fallback;
  final AlignmentGeometry alignment;

  /// Read aloud, for a picture that says something.
  final String? label;

  /// Whether it has the colour of an empty card until it is there, so that a row keeps its shape.
  final bool isCard;

  @override
  State<ServerPicture> createState() => _ServerPictureState();
}

class _ServerPictureState extends State<ServerPicture> {
  Timer? _again;
  int _attempt = 0;

  @override
  void didUpdateWidget(ServerPicture old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) {
      _again?.cancel();
      _again = null;
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  void _tryLater() => _again ??= Timer(retryDelay, _tryAgain);

  void _tryAgain() {
    _again = null;
    final isConnected = SessionScope.maybeOf(context)?.events.isConnected.value ?? true;
    isConnected ? setState(() => _attempt++) : _tryLater();
  }

  @override
  Widget build(BuildContext context) => Image(
    // An image that failed only loads again as a new one.
    key: ValueKey(_attempt),
    image: widget.image,
    fit: widget.fit,
    alignment: widget.alignment,
    gaplessPlayback: true,
    semanticLabel: widget.label,
    excludeFromSemantics: widget.label == null,
    frameBuilder: (_, picture, frame, _) {
      markPicture(context, isThere: frame != null);
      if (frame != null) {
        return picture;
      }

      if (_attempt > 0) {
        return widget.fallback;
      }

      // Behind it, because an older picture stays until the new one is there.
      return widget.isCard ? ColoredBox(color: Palette.surface, child: picture) : picture;
    },
    errorBuilder: (_, error, _) {
      markPicture(context, isThere: true);
      if (isOutage(error)) {
        _tryLater();
      }
      return widget.fallback;
    },
  );
}
