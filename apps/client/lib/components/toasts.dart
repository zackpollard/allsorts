import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';
import 'edges.dart';
import 'observe.dart';
import 'room.dart';

class Toast {
  const Toast(this.text, {this.title, this.icon, this.subject, this.duration = noticeDuration});

  final String? title;
  final String text;
  final IconData? icon;

  /// A newer toast about the same thing takes the place of the older one.
  final String? subject;
  final Duration duration;
}

/// Short messages in the corner, whichever screen is open. They never take the remote.
class Toasts {
  Toasts({required bool Function() isQuiet}) : _isQuiet = isQuiet;

  static const _most = 3;

  /// Whether nobody is to be told anything right now.
  final bool Function() _isQuiet;

  final shown = Observable<List<Toast>>(const []);

  void show(Toast toast) {
    if (_isQuiet()) {
      return;
    }

    final others = shown.value.where((other) => toast.subject == null || other.subject != toast.subject);
    final all = [...others, toast];
    shown.value = all.sublist(max(0, all.length - _most));
  }

  void remove(Toast toast) => shown.value = [...shown.value.where((other) => other != toast)];
}

class ToastHost extends StatelessWidget {
  const ToastHost({super.key, required this.toasts, required this.child});

  final Toasts toasts;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final sides = Room.marginsOf(context);
    return Stack(
      children: [
        child,
        PositionedDirectional(
          top: 32 + WithinEdges.of(context).top,
          start: sides.start,
          end: sides.end,
          child: IgnorePointer(
            child: Observe(
              toasts.shown,
              builder: (context, shown) => Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 12,
                children: [
                  for (final toast in shown)
                    _ToastView(key: ObjectKey(toast), toast: toast, onOver: () => toasts.remove(toast)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ToastView extends StatefulWidget {
  const _ToastView({super.key, required this.toast, required this.onOver});

  final Toast toast;
  final VoidCallback onOver;

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> {
  static const _width = 440.0;

  late final Timer _end;

  @override
  void initState() {
    super.initState();
    _end = Timer(widget.toast.duration, widget.onOver);
  }

  @override
  void dispose() {
    _end.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final toast = widget.toast;
    return Semantics(
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: _width),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(Sizes.radius)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            if (toast.icon case final IconData icon) Icon(icon, size: 24, color: Palette.accent),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (toast.title case final String title)
                    Text(title, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    toast.text,
                    style: toast.title == null ? TextStyles.label : TextStyles.small,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
