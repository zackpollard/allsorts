import 'package:flutter/widgets.dart';

import '../../components/line_mouse.dart';
import '../../constants.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Where someone can go in a book, in steps from its beginning to its end.
class BookPlaces {
  const BookPlaces({required this.count, required this.current, required this.describe, required this.onChoose});

  final int count;
  final int current;
  final String Function(int place) describe;
  final ValueChanged<int> onChoose;
}

/// The whole book as a line. Left and right move a mark along it, and select goes there.
class PlaceBar extends StatefulWidget {
  const PlaceBar({super.key, required this.places, required this.focusNode});

  final BookPlaces places;
  final FocusNode focusNode;

  @override
  State<PlaceBar> createState() => _PlaceBarState();
}

class _PlaceBarState extends State<PlaceBar> {
  /// Steps one press takes, by how long the key has been held.
  static const _strides = [1, 2, 5, 10];
  static const _height = 26.0;

  bool _hasFocus = false;
  bool _isPointed = false;
  int _held = 0;

  /// Null until the mark is moved.
  int? _target;

  BookPlaces get _places => widget.places;

  int get _last => _places.count - 1;

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left:
        _move(-1, press);
      case RemoteKey.right:
        _move(1, press);
      case RemoteKey.select when !press.isRepeat:
        _places.onChoose(_target ?? _places.current);
      case _:
        return false;
    }
    return true;
  }

  void _move(int direction, RemotePress press) {
    _held = press.isRepeat ? _held + 1 : 0;
    final stride = _strides[(_held ~/ repeatsPerStride).clamp(0, _strides.length - 1)];
    setState(() => _target = ((_target ?? _places.current) + direction * stride).clamp(0, _last));
  }

  double _share(int place) => _last <= 0 ? 0 : place / _last;

  int _placeAt(LineSpot spot) => (spot.share * _last).round();

  void _choose() {
    if (_target case final int target) {
      _places.onChoose(target);
    }
  }

  /// The page can be gone before the hand that holds the mark is.
  void _letGo() => mounted ? setState(() => _target = null) : null;

  @override
  Widget build(BuildContext context) {
    final target = _target ?? _places.current;
    final mark = AlignmentDirectional(_share(target) * 2 - 1, 0);
    return RemoteArea(
      focusNode: widget.focusNode,
      onPress: _onPress,
      onFocusChange: (hasFocus) => setState(() {
        _hasFocus = hasFocus;
        // With its first press after keys a finger takes the highlight away, and has hold of the mark already.
        _target = _isPointed ? _target : null;
      }),
      child: LineMouse(
        describe: (_, spot) => (share: _share(_placeAt(spot)), child: LineLabel(_places.describe(_placeAt(spot)))),
        onHold: (spot) => setState(() => _target = _placeAt(spot)),
        onDrop: _choose,
        onCancel: _letGo,
        onPoint: (isPointed) => setState(() => _isPointed = isPointed),
        child: SizedBox(
          height: _height,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Container(
                height: _hasFocus ? 9 : 7,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(color: const Color(0x66FFFFFF), borderRadius: BorderRadius.circular(5)),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: _share(_places.current),
                    heightFactor: 1,
                    child: const ColoredBox(color: Palette.accent),
                  ),
                ),
              ),
              if (_hasFocus || _target != null || Hands.areFingers(context))
                Align(
                  alignment: mark,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(color: Palette.focus, shape: BoxShape.circle),
                  ),
                ),
              if (_hasFocus && !_isPointed)
                Positioned(
                  bottom: _height + 10,
                  left: 0,
                  right: 0,
                  child: Align(alignment: mark, child: LineLabel(_places.describe(target))),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
