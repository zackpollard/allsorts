import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../theme.dart';
import 'pressable.dart';

/// A button of a [PlayingStrip].
class StripAction {
  const StripAction({required this.label, required this.icon, required this.onSelect, this.isOn = false});

  final String label;
  final IconData icon;

  /// Null while there is nothing to press.
  final VoidCallback? onSelect;
  final bool isOn;
}

/// What plays, at the lower edge of a page: a picture, two lines, some buttons, and how far it is. It is as high as the
/// room that a `LowerEdge` gives it.
class PlayingStrip extends StatefulWidget {
  const PlayingStrip({
    super.key,
    required this.picture,
    required this.title,
    this.text = '',
    this.actions = const [],
    this.progress,
    required this.onOpen,
  });

  static const pictureSize = 42.0;

  /// As large as [pictureSize].
  final Widget picture;
  final String title;
  final String text;
  final List<StripAction> actions;

  /// Draws a [StripProgress].
  final Widget? progress;

  /// For a tap beside the buttons, and for pulling it up. Null while there is nothing to open.
  final VoidCallback? onOpen;

  @override
  State<PlayingStrip> createState() => _PlayingStripState();
}

class _PlayingStripState extends State<PlayingStrip> {
  /// How far up a finger has to pull it, unless it throws it.
  static const _pullLength = 24.0;

  /// The button with the highlight, or -1 for all the rest.
  int _index = -1;
  bool _hasFocus = false;
  double _pulled = 0;

  @override
  void didUpdateWidget(PlayingStrip old) {
    super.didUpdateWidget(old);
    if (_index >= widget.actions.length) {
      _index = -1;
    }
  }

  void _highlight(int index) {
    if (index != _index) {
      setState(() => _index = index);
    }
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _index >= 0:
        _highlight(_index - 1);
      case RemoteKey.right when _index < widget.actions.length - 1:
        _highlight(_index + 1);
      case RemoteKey.select:
        if (!press.isRepeat) {
          (_index < 0 ? widget.onOpen : widget.actions[_index].onSelect)?.call();
        }
      case _:
        return false;
    }
    return true;
  }

  bool _onTab(TabPress press) {
    final next = press.from(_index + 1, count: widget.actions.length + 1);
    if (next != null) {
      _highlight(next - 1);
    }
    return next != null;
  }

  void _onPullEnd(DragEndDetails details) {
    if (_pulled < -_pullLength || details.velocity.pixelsPerSecond.dy < -kMinFlingVelocity) {
      widget.onOpen?.call();
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
    excludeFromSemantics: true,
    onVerticalDragStart: (_) => _pulled = 0,
    onVerticalDragUpdate: (details) => _pulled += details.delta.dy,
    onVerticalDragEnd: _onPullEnd,
    child: RemoteArea(
      onPress: _onPress,
      onTab: _onTab,
      onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Sizes.radius),
        child: ColoredBox(
          color: Palette.surfaceRaised,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _buildRest()),
                  for (final (index, action) in widget.actions.indexed) _buildButton(index, action),
                  const SizedBox(width: 4),
                ],
              ),
              if (widget.progress case final Widget progress)
                Positioned(left: 0, right: 0, bottom: 0, height: StripProgress._height, child: progress),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildRest() {
    final isLit = _hasFocus && _index < 0;
    return Pressable(
      onHighlight: ({required isPointed}) => _highlight(-1),
      onPress: widget.onOpen,
      child: Semantics(
        button: widget.onOpen != null,
        label: [widget.title, widget.text].where((line) => line.isNotEmpty).join(', '),
        excludeSemantics: true,
        child: Container(
          color: isLit ? Palette.focus : Palette.clear,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            spacing: 12,
            children: [
              SizedBox.square(dimension: PlayingStrip.pictureSize, child: widget.picture),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _line(
                      widget.title,
                      TextStyles.small.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isLit ? Palette.onFocus : Palette.text,
                      ),
                    ),
                    if (widget.text.isNotEmpty)
                      _line(
                        widget.text,
                        TextStyles.small.copyWith(
                          fontSize: 13,
                          color: isLit ? Palette.surfaceRaised : Palette.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(String text, TextStyle style) => Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _buildButton(int index, StripAction action) {
    final isLit = _hasFocus && _index == index;
    return Pressable(
      onHighlight: ({required isPointed}) => _highlight(index),
      onPress: action.onSelect,
      child: Semantics(
        button: true,
        enabled: action.onSelect != null,
        label: action.label,
        child: SizedBox(
          width: 48,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(color: isLit ? Palette.focus : Palette.clear, shape: BoxShape.circle),
              child: Icon(
                action.icon,
                size: 26,
                color: switch (action) {
                  _ when isLit => Palette.onFocus,
                  StripAction(isOn: true) => Palette.accent,
                  StripAction(onSelect: null) => Palette.textMuted,
                  _ => Palette.text,
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How far what plays is, along the lower side of a [PlayingStrip].
class StripProgress extends StatelessWidget {
  const StripProgress(this.share, {super.key});

  static const _height = 3.0;

  /// From 0 to 1.
  final double share;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0x26FFFFFF),
    child: FractionallySizedBox(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: share,
      child: const ColoredBox(color: Palette.accent),
    ),
  );
}
