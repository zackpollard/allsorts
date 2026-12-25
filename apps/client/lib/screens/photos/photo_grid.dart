import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/edges.dart';
import '../../components/focus_frame.dart';
import '../../components/highlight_scroll.dart';
import '../../components/item_card.dart';
import '../../components/kept.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../theme.dart';

/// Pictures close together, as one stop for the remote. Whoever shows it keeps the highlighted place,
/// because that has to survive a reload and follows the pictures seen in the viewer.
class PhotoGrid extends StatefulWidget {
  const PhotoGrid({
    super.key,
    required this.items,
    required this.index,
    required this.onHighlight,
    required this.onSelect,
    required this.onHold,
    this.focusNode,
  });

  final PagedList<BaseItemDto> items;
  final int index;
  final ValueChanged<int> onHighlight;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onHold;
  final FocusNode? focusNode;

  @override
  State<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends State<PhotoGrid> {
  static const _onTv = 6;
  static const _gap = 10.0;
  static const _rowExtent = PhotoTile.height + _gap;

  /// Focused tiles grow past the edge of the first row.
  static const _topSpace = 10.0;

  /// Rows one press covers, by how long the key has been held.
  static const _strides = [1, 2, 4, 8];

  /// Keeps one row in view above the highlighted one.
  late final _scroll = HighlightScroll(
    (_) => (_index ~/ _columns - 1) * _rowExtent,
    onHand: Hands.follow(context, _stayInSight),
  );

  /// The photo that the mouse brought the highlight to. The grid stays where it is for that.
  int? _pointed;
  int _columns = _onTv;
  bool _hasFocus = false;
  int _held = 0;

  int get _total => widget.items.total ?? 0;

  int get _index => widget.index;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll.lower = WithinEdges.lowerOf(context);
    final room = MediaQuery.sizeOf(context).width - Room.marginsOf(context).horizontal + _gap;
    final fewest = Room.of(context).isAmple ? _onTv : 3;
    final columns = max(fewest, (room / (PhotoTile.pictureWidth + _gap)).round());
    if (columns != _columns) {
      _columns = columns;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scroll.reveal(duration: Duration.zero));
    }
  }

  @override
  void didUpdateWidget(PhotoGrid old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index && widget.index != _pointed) {
      _scroll.reveal();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    _pointed = null;
    _held = press.isRepeat ? _held + 1 : 0;
    final stride = _strides[(_held ~/ repeatsPerStride).clamp(0, _strides.length - 1)];
    final column = _index % _columns;
    final lastRow = (_total - 1) ~/ _columns;
    final row = _index ~/ _columns;
    switch (press.key) {
      case RemoteKey.left when column > 0:
        _highlight(_index - 1);
      case RemoteKey.right when column < _columns - 1 && _index < _total - 1:
        _highlight(_index + 1);
      case RemoteKey.left || RemoteKey.right:
        break;
      case RemoteKey.up when row > 0:
        _highlight(_index - _columns * stride.clamp(1, row));
      case RemoteKey.up when press.isRepeat:
        // Holding the key stops at the top rather than run on into the buttons above.
        break;
      case RemoteKey.down when row < lastRow:
        // The last row may be shorter.
        _highlight((_index + _columns * stride.clamp(1, lastRow - row)).clamp(0, _total - 1));
      case RemoteKey.down:
        break;
      case RemoteKey.select when !press.isRepeat:
        widget.items[_index] == null ? unawaited(widget.items.retry(_index)) : widget.onSelect(_index);
      case RemoteKey.select:
        break;
      case _:
        return false;
    }
    return true;
  }

  void _highlight(int index) {
    widget.onHighlight(index);
    unawaited(widget.items.retry(index));
  }

  void _point(int index) {
    _pointed = index;
    if (index != _index) {
      _highlight(index);
    }
  }

  void _stayInSight() {
    final row = _scroll.lineInSight(_index ~/ _columns, extent: _rowExtent, before: _topSpace);
    _point(min(row * _columns + _index % _columns, max(0, _total - 1)));
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: true,
    onPress: _onPress,
    onHold: () => widget.items[_index] == null ? null : widget.onHold(_index),
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: GridView.builder(
      controller: _scroll,
      padding: Room.marginsOf(context).copyWith(top: _topSpace, bottom: 40 + _scroll.lower),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        mainAxisExtent: PhotoTile.height,
        mainAxisSpacing: _gap,
        crossAxisSpacing: _gap,
      ),
      itemCount: _total,
      itemBuilder: (context, index) {
        unawaited(widget.items.ensure(index));
        final item = widget.items[index];
        return Pressable(
          onHighlight: ({required isPointed}) => isPointed ? _point(index) : null,
          onPress: item == null ? null : () => widget.onSelect(index),
          onHold: item == null ? null : () => widget.onHold(index),
          child: PhotoTile(item: item, isFocused: _hasFocus && index == _index),
        );
      },
    ),
  );
}

/// One picture, video or folder.
class PhotoTile extends StatelessWidget {
  const PhotoTile({super.key, required this.item, required this.isFocused, this.isTight = false});

  static const height = 140.0;

  /// About as wide as a tile, for asking the server for the right size.
  static const pictureWidth = 190.0;

  /// Null while it is still loading.
  final BaseItemDto? item;
  final bool isFocused;

  /// Whether it is one of many small ones close together. It only says there that something is a video.
  final bool isTight;

  @override
  Widget build(BuildContext context) => Kept(looks: (item, isFocused), builder: _tile);

  Widget _tile() {
    final item = this.item;
    final radius = isTight ? _tightRadius : _radius;
    return Semantics(
      label: item?.name,
      selected: isFocused,
      child: FocusFrame(
        isFocused: isFocused,
        radius: radius,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: item == null
              ? const ColoredBox(color: Palette.surface, child: SizedBox.expand())
              : Stack(fit: StackFit.expand, children: _layers(item)),
        ),
      ),
    );
  }

  static const _radius = 6.0;
  static const _tightRadius = 4.0;

  List<Widget> _layers(BaseItemDto item) {
    final isFolder = item.isPhotoFolder;
    final isVideo = item.type == BaseItemKind.video;
    return [
      ArtworkImage(
        artwork: item.wide,
        width: pictureWidth,
        isCard: true,
        name: isFolder ? null : item.name,
        icon: isFolder ? AppIcons.folder : (isVideo ? AppIcons.movie : AppIcons.photo),
      ),
      if (item.isFavorite)
        Positioned(
          top: isTight ? null : 7,
          bottom: isTight ? 6 : null,
          right: isTight ? 6 : 7,
          child: const Icon(AppIcons.favorite, size: 18, color: Palette.accent),
        ),
      if (isFolder)
        _Strip(icon: AppIcons.folder, text: item.name ?? '')
      else if (isVideo && isTight)
        const Positioned(top: 5, right: 5, child: _VideoSign())
      else if (isVideo)
        _Strip(icon: AppIcons.play, text: item.runtime == null ? '' : formatClock(item.runtime!)),
      if (item.progress case final double progress)
        Positioned(left: 0, right: 0, bottom: 0, child: ProgressLine(progress: progress, height: 4)),
    ];
  }
}

class _VideoSign extends StatelessWidget {
  const _VideoSign();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(3),
      child: Icon(AppIcons.play, size: 18, color: Palette.text),
    ),
  );
}

/// A line of text at the bottom of a picture.
class _Strip extends StatelessWidget {
  const _Strip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomCenter,
    child: Container(
      padding: const EdgeInsets.fromLTRB(9, 20, 9, 7),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Palette.clear, Palette.scrim],
        ),
      ),
      child: Row(
        spacing: 7,
        children: [
          Icon(icon, size: 18, color: Palette.text),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyles.small.copyWith(color: Palette.text),
            ),
          ),
        ],
      ),
    ),
  );
}
