import 'dart:math';
import 'dart:ui' show clampDouble;

import 'package:flutter/widgets.dart';

import 'desk_text.dart';

/// Moves the pages up while the keyboard of the system would hide what someone types into, and only as far as it takes.
/// Nothing on them is laid out anew.
class KeyboardRoom extends StatefulWidget {
  const KeyboardRoom({super.key, required this.child});

  final Widget child;

  @override
  State<KeyboardRoom> createState() => _KeyboardRoomState();
}

class _KeyboardRoomState extends State<KeyboardRoom> {
  /// Between the text and the keyboard, for the box around the text.
  static const _gap = 28.0;

  final _pages = GlobalKey();
  double _shift = 0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_measureLater);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_measureLater);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.viewInsetsOf(context);
    _measureLater();
  }

  void _measureLater() => WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _measure() : null);

  void _measure() {
    final shift = _findShift();
    if (shift != _shift) {
      setState(() => _shift = shift);
    }
  }

  double _findShift() {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final field = keyboard > 0 ? DeskText.inUse?.context : null;
    final text = field?.findRenderObject() as RenderBox?;
    if (text == null || field?.findAncestorWidgetOfExactType<AboveKeyboard>() != null) {
      return 0;
    }

    final pages = _pages.currentContext!.findRenderObject()! as RenderBox;
    final end = text.localToGlobal(text.size.bottomLeft(Offset.zero), ancestor: pages).dy + _gap;
    return clampDouble(end - (pages.size.height - keyboard), 0, keyboard);
  }

  @override
  Widget build(BuildContext context) => Transform.translate(
    offset: Offset(0, -_shift),
    child: KeyedSubtree(key: _pages, child: widget.child),
  );
}

/// Ends a page above the keyboard of the system, for one that scrolls: then nothing on it is out of reach while someone
/// types. Inside, that is the whole screen. Such a page stays where it is, see [KeyboardRoom].
class AboveKeyboard extends StatelessWidget {
  const AboveKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // The keyboard covers what the system has down there.
    final edges = media.viewPadding.copyWith(bottom: max(0, media.viewPadding.bottom - keyboard));
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: MediaQuery(
        data: media.copyWith(
          size: Size(media.size.width, max(0, media.size.height - keyboard)),
          padding: edges,
          viewPadding: edges,
          viewInsets: EdgeInsets.zero,
        ),
        child: child,
      ),
    );
  }
}
