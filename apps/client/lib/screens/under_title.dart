import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/fitted_line.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/single_stop.dart';
import '../components/spoken_heading.dart';
import '../components/tabbed_view.dart';
import '../components/way_back.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../theme.dart';
import 'screen_corner.dart';

/// How much is in the list below a title.
class _Count {
  final value = Observable<int?>(null);

  /// Who said so last. When that goes away, nobody knows any more.
  Object? teller;
}

/// A page that has what one of the first screen has, under its [title]. On a small page that also says how much is there,
/// see [TitleCount].
class UnderTitle extends StatefulWidget {
  const UnderTitle(this.title, {super.key, this.onSelect, required this.node, required this.child});

  /// Null where what is below has its own.
  final String? title;

  /// Leads straight to others of its kind on a small page. On any other they are not far.
  final VoidCallback? onSelect;

  /// Of what is below.
  final PageNode node;
  final Widget child;

  @override
  State<UnderTitle> createState() => _UnderTitleState();
}

class _UnderTitleState extends State<UnderTitle> {
  final _node = FocusNode();
  final _count = _Count();

  VoidCallback? get _onSelect => widget.title != null && Room.of(context).isTight ? widget.onSelect : null;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when !press.isRepeat && !_node.hasFocus && _onSelect != null:
        _node.requestFocus();
      case RemoteKey.down when _node.hasFocus:
        widget.node.top.requestFocus();
      case RemoteKey.right when _node.hasFocus:
        return ScreenCorner.enter(context);
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: _Counted(
      count: widget.title != null && Room.of(context).isTight ? _count : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (widget.title case final String title) TitleAbove(title, node: _node, onSelect: _onSelect),
        ],
      ),
    ),
  );
}

/// The name of a page that has what one of the first screen has: it stands where the places are there.
class TitleAbove extends StatelessWidget {
  const TitleAbove(this.title, {super.key, this.node, this.onSelect});

  /// Around the words of a button. They stand where they do without one.
  static const _inset = Size(10, 4);

  final String title;
  final FocusNode? node;

  /// See [UnderTitle.onSelect].
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) {
    final margins = Room.marginsOf(context);
    final room = Room.of(context);
    final inset = onSelect == null ? Size.zero : _inset;
    return PositionedDirectional(
      top: (room.isAmple ? 32 : 14) - inset.height,
      start:
          margins.start + (room.hasLine && ModalRoute.canPopOf(context)! ? BackArrow.sizeIn(context) : 0) - inset.width,
      end: margins.end,
      child: room.isTight ? _buildWithCount(context) : _buildName(isTight: false),
    );
  }

  Widget _buildName({Color color = Palette.text, bool isTight = true}) {
    final style = TextStyles.title.copyWith(color: color);
    return SpokenHeading(
      child: isTight
          ? FittedLine(title, style: style)
          : Text(title, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  Widget _buildWithCount(BuildContext context) => Row(
    children: [
      Flexible(
        child: switch ((node, onSelect)) {
          (final node?, final onSelect?) => SingleStop(focusNode: node, onSelect: onSelect, builder: _buildButton),
          _ => _buildName(),
        },
      ),
      if (_Counted.of(context) case _Count(:final value) when !RoomText.isLarge(context))
        Observe(
          value,
          builder: (context, count) => count == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsetsDirectional.only(start: onSelect == null ? 12 : 4),
                  child: SpokenAside(
                    child: Text(formatNumber(count), semanticsLabel: plural('items', count), style: TextStyles.small),
                  ),
                ),
        ),
      const CornerSpace.beside(),
    ],
  );

  Widget _buildButton(BuildContext context, {required bool isFocused}) {
    final color = isFocused ? Palette.onFocus : Palette.text;
    return Semantics(
      button: true,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: _inset.width, vertical: _inset.height),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : null,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Flexible(child: _buildName(color: color)),
            Icon(AppIcons.arrowDown, size: 26, color: isFocused ? color : Palette.textMuted),
          ],
        ),
      ),
    );
  }
}

class _Counted extends InheritedWidget {
  const _Counted({required this.count, required super.child});

  final _Count? count;

  static _Count? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_Counted>()?.count;

  @override
  bool updateShouldNotify(_Counted old) => count != old.count;
}

/// Has the title of the page say how much is in the list that [child] is, on a small page. Null while nobody knows.
class TitleCount extends StatefulWidget {
  const TitleCount(this.count, {super.key, required this.child});

  final int? count;
  final Widget child;

  @override
  State<TitleCount> createState() => _TitleCountState();
}

class _TitleCountState extends State<TitleCount> {
  _Count? _above;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _above = _Counted.of(context);
    _tell();
  }

  @override
  void didUpdateWidget(TitleCount old) {
    super.didUpdateWidget(old);
    if (old.count != widget.count) {
      _tell();
    }
  }

  @override
  void dispose() {
    _say(_above, null, isLast: true);
    super.dispose();
  }

  void _tell() => _say(_above, widget.count);

  /// The title is drawn before the list, so it hears of it with the next frame.
  void _say(_Count? above, int? count, {bool isLast = false}) {
    if (above == null) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (isLast ? above.teller == this : mounted) {
        above
          ..teller = this
          ..value.value = count;
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
