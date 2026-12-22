import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../theme.dart';

/// Says what the keys do while looking closely, long enough to read it.
class ZoomHint extends StatefulWidget {
  const ZoomHint({super.key});

  @override
  State<ZoomHint> createState() => _ZoomHintState();
}

class _ZoomHintState extends State<ZoomHint> {
  late final Timer _end;
  bool _isOver = false;

  @override
  void initState() {
    super.initState();
    _end = Timer(controlsTimeout, () => setState(() => _isOver = true));
  }

  @override
  void dispose() {
    _end.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _isOver ? 0 : 1,
    duration: scrollDuration,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        margin: const EdgeInsets.only(bottom: 30),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Text(t('zoom_hint'), style: TextStyles.small.copyWith(color: Palette.text)),
      ),
    ),
  );
}
