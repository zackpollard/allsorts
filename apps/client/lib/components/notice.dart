import 'dart:async';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';

OverlayEntry? _shown;

/// Says something in passing, above whatever is on screen. A new one replaces the one before.
void showNotice(BuildContext context, String text) {
  _shown?.remove();
  final overlay = Navigator.of(context).overlay!;
  final notice = _shown = OverlayEntry(
    builder: (_) => _Notice(
      text: text,
      onEnd: () {
        _shown?.remove();
        _shown = null;
      },
    ),
  );
  overlay.insert(notice);
}

class _Notice extends StatefulWidget {
  const _Notice({required this.text, required this.onEnd});

  final String text;
  final VoidCallback onEnd;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> with SingleTickerProviderStateMixin {
  late final AnimationController _presence;
  Timer? _end;

  @override
  void initState() {
    super.initState();
    _presence = AnimationController(vsync: this, duration: routeDuration);
    unawaited(_presence.forward());
    _end = Timer(noticeDuration, () => unawaited(_leave()));
  }

  @override
  void dispose() {
    _end?.cancel();
    _presence.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    await _presence.reverse();
    if (mounted) {
      widget.onEnd();
    }
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: FadeTransition(
      opacity: _presence,
      child: Semantics(
        liveRegion: true,
        child: Container(
          margin: const EdgeInsets.only(bottom: 44),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          constraints: const BoxConstraints(maxWidth: 820),
          decoration: BoxDecoration(
            color: Palette.surfaceRaised,
            borderRadius: BorderRadius.circular(Sizes.radius),
            border: Border.all(color: Palette.background, width: 2),
          ),
          child: Text(
            widget.text,
            style: TextStyles.label,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ),
  );
}
