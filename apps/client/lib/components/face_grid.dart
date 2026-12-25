import 'dart:math';

import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../input/tab_stops.dart';
import 'face.dart';
import 'pressable.dart';
import 'room.dart';

/// People as large faces, in as many lines as that takes. For the keys it is one stop.
class FaceGrid extends StatefulWidget {
  const FaceGrid({
    super.key,
    required this.count,
    required this.builder,
    required this.onSelect,
    this.onHold,
    this.initialIndex = 0,
    this.isAutofocused = false,
  });

  final int count;

  /// Someone's [Face], with a picture of that [size].
  final Widget Function(int index, {required double size, required bool isFocused}) builder;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onHold;

  /// Where the highlight starts.
  final int initialIndex;
  final bool isAutofocused;

  @override
  State<FaceGrid> createState() => _FaceGridState();
}

class _FaceGridState extends State<FaceGrid> {
  static const _gap = 20.0;

  /// Wider than a face, for the name below it.
  static const _spare = 28.0;

  /// So many can be larger than others.
  static const _few = 4;

  late int _index = widget.initialIndex;
  int _perLine = 1;
  bool _hasFocus = false;

  @override
  void didUpdateWidget(FaceGrid old) {
    super.didUpdateWidget(old);
    _index = _index.clamp(0, max(0, widget.count - 1));
  }

  int? _neighbour(RemoteKey key) => switch (key) {
    RemoteKey.left when _index % _perLine > 0 => _index - 1,
    RemoteKey.right when _index % _perLine < _perLine - 1 && _index < widget.count - 1 => _index + 1,
    RemoteKey.up when _index >= _perLine => _index - _perLine,
    RemoteKey.down when _index ~/ _perLine < (widget.count - 1) ~/ _perLine => min(_index + _perLine, widget.count - 1),
    _ => null,
  };

  bool _onPress(RemotePress press) {
    if (_neighbour(press.key) case final int next) {
      _highlight(next);
      return true;
    }

    if (press.key != RemoteKey.select) {
      return false;
    }

    if (!press.isRepeat && widget.count > 0) {
      widget.onSelect(_index);
    }
    return true;
  }

  bool _onTab(TabPress press) {
    final next = press.from(_index, count: widget.count);
    if (next != null) {
      _highlight(next);
    }
    return next != null;
  }

  void _highlight(int index) => setState(() => _index = index);

  /// Few people are easier to hit, and four of them make a square rather than three and one.
  static ({double size, int perLine}) _measure(double width, {required int count, required bool isLow}) {
    final size = switch (count) {
      _ when isLow => 88.0,
      <= _few => 120.0,
      _ => 96.0,
    };
    final most = max(1, (width + _gap) ~/ (size + _gap));
    return (size: size, perLine: most == 3 && count == _few ? 2 : min(most, max(1, count)));
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onTab: _onTab,
    onHold: widget.onHold == null ? null : () => widget.onHold!(_index),
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: LayoutBuilder(
      builder: (context, room) {
        final (:size, :perLine) = _measure(room.maxWidth, count: widget.count, isLow: Room.of(context).isLow);
        _perLine = perLine;
        final width = min(size + _spare, (room.maxWidth - _gap * (perLine - 1)) / perLine);
        return Column(
          mainAxisSize: MainAxisSize.min,
          spacing: _gap,
          children: [
            for (var first = 0; first < widget.count; first += perLine)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: _gap,
                children: [
                  for (var index = first; index < min(first + perLine, widget.count); index++)
                    SizedBox(
                      width: width,
                      child: _face(index, size: size),
                    ),
                ],
              ),
          ],
        );
      },
    ),
  );

  Widget _face(int index, {required double size}) => Pressable(
    onHighlight: ({required isPointed}) => _highlight(index),
    onPress: () => widget.onSelect(index),
    onHold: widget.onHold == null ? null : () => widget.onHold!(index),
    child: widget.builder(index, size: size, isFocused: _hasFocus && index == _index),
  );
}
