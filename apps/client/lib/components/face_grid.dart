import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import 'face.dart';
import 'lower_edge.dart';
import 'pressable.dart';
import 'room.dart';

/// How large the pictures are, how wide each is together with its name, and how many of them stand beside each other.
typedef FaceForm = ({double size, double width, int perLine});

/// People as large faces, or anything else with a picture and a name, in as many lines as that takes. For the keys it is
/// one stop.
class FaceGrid extends StatefulWidget {
  const FaceGrid({
    super.key,
    required this.count,
    required this.builder,
    required this.onSelect,
    this.onHold,
    this.form,
    this.initialIndex,
    this.isAutofocused = false,
  });

  /// Between two of them, and between two lines.
  static const gap = 20.0;

  /// The most that each of them can have in a line of that [width].
  static double widthIn(double width, {required int perLine}) => (width + gap) / perLine - gap;

  final int count;

  /// Someone's [Face], with a picture of that [size].
  final Widget Function(int index, {required double size, required bool isFocused}) builder;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onHold;

  /// Null where their number decides.
  final FaceForm? form;

  /// Where the highlight starts, in sight from the beginning. Without it that is the first one, and the page stays as it is.
  final int? initialIndex;
  final bool isAutofocused;

  @override
  State<FaceGrid> createState() => _FaceGridState();
}

class _FaceGridState extends State<FaceGrid> {
  /// Wider than a face, for the name below it.
  static const _spare = 28.0;

  /// So many can be larger than others.
  static const _few = 4;

  late int _index = widget.initialIndex ?? 0;
  late List<GlobalKey> _faces = _newFaces();
  int _perLine = 1;
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialIndex != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _reveal(duration: Duration.zero) : null);
    }
  }

  @override
  void didUpdateWidget(FaceGrid old) {
    super.didUpdateWidget(old);
    if (widget.count != old.count) {
      _faces = _newFaces();
    }
    _index = _index.clamp(0, max(0, widget.count - 1));
  }

  List<GlobalKey> _newFaces() => [for (var index = 0; index < widget.count; index++) GlobalKey()];

  int? _neighbour(RemoteKey key) => switch (key) {
    RemoteKey.left when _index % _perLine > 0 => _index - 1,
    RemoteKey.right when _index % _perLine < _perLine - 1 && _index < widget.count - 1 => _index + 1,
    RemoteKey.up when _index >= _perLine => _index - _perLine,
    RemoteKey.down when _index ~/ _perLine < (widget.count - 1) ~/ _perLine => min(_index + _perLine, widget.count - 1),
    _ => null,
  };

  bool _onPress(RemotePress press) {
    if (_neighbour(press.key) case final int next) {
      _goTo(next);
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
      _goTo(next);
    }
    return next != null;
  }

  void _highlight(int index) => setState(() => _index = index);

  void _goTo(int index) {
    _highlight(index);
    _reveal();
  }

  /// A small page may have some of them out of sight, or below what stands at its foot.
  void _reveal({Duration duration = scrollDuration}) {
    if (_faces.elementAtOrNull(_index)?.currentContext?.findRenderObject() case final RenderBox face) {
      final foot = EdgeInsets.only(bottom: LowerEdge.heightIn(context));
      face.showOnScreen(rect: foot.inflateRect(Offset.zero & face.size), duration: duration);
    }
  }

  /// Few people are easier to hit, and four of them make a square rather than three and one.
  static FaceForm _measure(double width, {required int count, required bool isLow}) {
    final size = switch (count) {
      _ when isLow => 88.0,
      <= _few => 120.0,
      _ => 96.0,
    };
    final most = max(1, (width + FaceGrid.gap) ~/ (size + FaceGrid.gap));
    final perLine = most == 3 && count == _few ? 2 : min(most, max(1, count));
    return (size: size, width: min(size + _spare, FaceGrid.widthIn(width, perLine: perLine)), perLine: perLine);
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
        final (:size, :width, :perLine) =
            widget.form ?? _measure(room.maxWidth, count: widget.count, isLow: Room.of(context).isLow);
        _perLine = perLine;
        return Column(
          mainAxisSize: MainAxisSize.min,
          spacing: FaceGrid.gap,
          children: [
            for (var first = 0; first < widget.count; first += perLine)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: FaceGrid.gap,
                children: [
                  for (var index = first; index < min(first + perLine, widget.count); index++)
                    SizedBox(
                      key: _faces[index],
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
