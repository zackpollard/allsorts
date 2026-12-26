import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../scope.dart';
import '../theme.dart';
import 'observe.dart';

/// Plays the song or video that belongs to [item] while its page is in front, for those who want that.
///
/// Fills the page right above its [Backdrop], below everything else. Shows nothing for a song.
class ThemeMedia extends StatefulWidget {
  const ThemeMedia({super.key, required this.item});

  final BaseItemDto item;

  @override
  State<ThemeMedia> createState() => _ThemeMediaState();
}

class _ThemeMediaState extends State<ThemeMedia> {
  late final ThemePlayer _theme = SessionScope.of(context).theme;
  bool _isInFront = false;

  /// Screens stop their animations while another one covers them, which is how this one knows.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isInFront = TickerMode.valuesOf(context).enabled;
    if (isInFront != _isInFront) {
      _isInFront = isInFront;
      isInFront ? _show() : unawaited(_theme.leave(this));
    }
  }

  @override
  void didUpdateWidget(ThemeMedia old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id && _isInFront) {
      _show();
    }
  }

  @override
  void dispose() {
    unawaited(_theme.leave(this));
    super.dispose();
  }

  void _show() => unawaited(_theme.show(this, widget.item));

  @override
  Widget build(BuildContext context) => Observe(
    _theme.hasPicture,
    builder: (context, hasPicture) => hasPicture && _isInFront
        ? Stack(
            fit: StackFit.expand,
            children: [
              ServicesScope.of(context).platform.buildVideo(context),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [
                      Color(0xF2000000 | Palette.ground),
                      Color(0x99000000 | Palette.ground),
                      Color(0x33000000 | Palette.ground),
                    ],
                    stops: [0, 0.5, 1],
                  ),
                ),
              ),
            ],
          )
        : const SizedBox.shrink(),
  );
}
