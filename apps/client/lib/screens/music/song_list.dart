import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/choice_mark.dart';
import '../../components/edges.dart';
import '../../components/highlight_scroll.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/measured.dart';
import '../../components/message_panel.dart';
import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/row_pull.dart';
import '../../components/row_taking.dart';
import '../../components/row_tools.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../downloads/here_sign.dart';

/// Songs under each other, or videos that are lined up, as one stop for the remote. Stays quick however many there are:
/// only the rows on screen exist, and a move of the highlight draws two of them again.
class SongList extends StatefulWidget {
  const SongList({
    super.key,
    required this.songs,
    required this.onSelect,
    required this.onHold,
    this.highlight,
    this.focusNode,
    this.isAutofocused = false,
    this.isNumbered = false,
    this.hasArtists = true,
    this.hasAlbums = false,
    this.headings = const {},
    this.playingIndex,
    this.movingIndex,
    this.onPress,
    this.emptyMessage,
    this.emptyAction,
    this.padding,
    this.head,
    this.pull,
    this.taking,
    this.isFitted = false,
    this.chosen,
  });

  static double rowHeightOf(BuildContext context) => (Room.of(context).isNarrow ? 60 : 58) * RoomText.growthOf(context);

  final PagedList<BaseItemDto> songs;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onHold;

  /// Lets someone else know and move the highlighted row.
  final ValueNotifier<int>? highlight;
  final FocusNode? focusNode;
  final bool isAutofocused;

  /// Shows track numbers instead of covers.
  final bool isNumbered;
  final bool hasArtists;
  final bool hasAlbums;

  /// Titles above some of the rows, such as the discs of an album.
  final Map<int, String> headings;

  /// The row that plays, for lists where the same song can be more than once.
  final int? playingIndex;

  /// The row that is being carried to another place.
  final int? movingIndex;

  /// Sees every press first. Returns whether it used it.
  final bool Function(RemotePress press)? onPress;

  /// Shown when the list turns out to be empty.
  final String? emptyMessage;

  /// Something to do about that, for select.
  final RowAction? emptyAction;

  /// Around the rows. The margins of the page, unless told otherwise.
  final EdgeInsetsGeometry? padding;

  /// Stands above the songs and scrolls away with them. The remote gets there through whoever shows it.
  final Widget? head;

  /// Where there are fingers, rows have a grip with it. Where the row goes is told by [highlight].
  final RowPull? pull;

  /// Where there are fingers, they pull rows out with it.
  final RowTaking? taking;

  /// Whether it is no higher than its songs.
  final bool isFitted;

  /// Those that are marked while someone chooses several, as in a grid of cards.
  final ChosenTitles? chosen;

  @override
  State<SongList> createState() => _SongListState();
}

class _SongListState extends State<SongList> with SingleTickerProviderStateMixin {
  /// Rows around the highlight that have to be there soon.
  static const _near = 20;

  /// Lists shorter than this many rows are moved through one by one.
  static const _rowsPerStep = 50;

  late final MusicPlayer _music = SessionScope.of(context).music;
  late final Session _session = SessionScope.of(context);
  late final void Function() _stop;
  late void Function() _stopSongs;
  late final _scroll = HighlightScroll(
    _offsetIn,
    extentOf: () => _rowHeight,
    onHand: Hands.follow(context, _stayInSight),
  );
  final _ownHighlight = ValueNotifier(0);
  final _hasFocus = ValueNotifier(false);
  Timer? _passing;
  Timer? _arrival;
  int _direction = 1;

  /// The highlighted song. Null until it is here.
  String? _id;

  /// Whether the highlight passes over songs too fast to read them.
  bool _isFlying = false;
  int _heldSteps = 0;
  late double _rowHeight;
  late double _headingHeight;
  late EdgeInsets _padding;
  final _headNode = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _headKey = GlobalKey();

  /// Of what stands above the songs, once that was laid out.
  double _headHeight = 0;

  /// The song that the mouse brought the highlight to. The list stays where it is for that.
  int? _pointed;

  /// Whether there are fingers, which have a button and a grip on each row.
  bool _isTouched = false;
  PulledRow? _pulledRow;

  PulledRow get _pulled => _pulledRow ??= PulledRow(
    vsync: this,
    lift: _lift,
    boxOf: () =>
        (box: context.findRenderObject()! as RenderBox, height: _scroll.position.viewportDimension - _scroll.lower),
    topOf: (index) => _top + index * _rowHeight - _scroll.offset,
    onChange: () => setState(() {}),
    onMove: _pullTo,
    scrollBy: (distance) => _scroll.jumpTo((_scroll.offset + distance).clamp(0, _scroll.position.maxScrollExtent)),
  );

  bool get _isPulling => _pulledRow?.top != null;

  /// Above the first song.
  double get _top => _headHeight + _padding.top;

  ValueNotifier<int> get _highlight => widget.highlight ?? _ownHighlight;

  int get _index => _highlight.value;

  int get _count => widget.songs.total ?? 0;

  @override
  void initState() {
    super.initState();
    _stop = _music.song.listen((_) => setState(() {}));
    _stopSongs = widget.songs.revision.listen((_) => _onSongs());
    _highlight.addListener(_onMoved);
    _follow();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTouched = Hands.canTouch(context);
    _measure();
  }

  void _measure() {
    _rowHeight = SongList.rowHeightOf(context);
    _headingHeight = SongHeading.heightOf(context);
    _scroll.lower = WithinEdges.lowerOf(context);
    final padding = widget.padding ?? Room.marginsOf(context, inset: SongRow.inset).copyWith(bottom: 40);
    _padding = padding.resolve(Directionality.of(context)) + EdgeInsets.only(bottom: _scroll.lower);
  }

  @override
  void didUpdateWidget(SongList old) {
    super.didUpdateWidget(old);
    _measure();
    if (old.songs != widget.songs) {
      _stopSongs();
      _stopSongs = widget.songs.revision.listen((_) => _onSongs());
    }
    if (old.highlight != widget.highlight) {
      (old.highlight ?? _ownHighlight).removeListener(_onMoved);
      _highlight.addListener(_onMoved);
    }
    _follow();
    _load();
  }

  void _onSongs() {
    setState(_follow);
    _load();
  }

  /// Keeps the highlight on the same song when others come or go around it. Where a song can be in the list more than
  /// once, whoever made the list does that.
  void _follow() {
    final near = min(_index, max(0, _count - 1));
    final here = widget.songs[near]?.id;
    final isElsewhere = widget.playingIndex == null && here != null && _id != null && here != _id;
    final index = isElsewhere ? widget.songs.find((song) => song.id == _id, near: near) ?? near : near;
    if (index == _index) {
      _id = here ?? _id;
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _highlight.value = index;
        _scroll.reveal(duration: Duration.zero);
      }
    });
  }

  @override
  void dispose() {
    _pulledRow?.dispose();
    _passing?.cancel();
    _arrival?.cancel();
    _stop();
    _stopSongs();
    _highlight.removeListener(_onMoved);
    _ownHighlight.dispose();
    _hasFocus.dispose();
    _headNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  RowPull? _lift(int index) {
    if (!widget.pull!.onLift(index)) {
      return null;
    }

    _point(index);
    return widget.pull;
  }

  /// Whichever row the pulled one lies on most gives way to it.
  void _pullTo(double top) => _point(((top + _scroll.offset - _top) / _rowHeight).round().clamp(0, max(0, _count - 1)));

  /// The highlight goes there, and the list stays where it is.
  void _point(int index) {
    _pointed = index;
    _highlight.value = index;
  }

  /// What select does while there are no songs.
  void _remedy() => widget.songs.failure == null ? widget.emptyAction?.onSelect() : _retry();

  bool _onPress(RemotePress press) {
    _pointed = null;
    if (_count == 0) {
      if (press.key == RemoteKey.select && !press.isRepeat) {
        _remedy();
      }
      return press.key == RemoteKey.select;
    }

    if (widget.onPress?.call(press) ?? false) {
      return true;
    }

    switch (press.key) {
      case RemoteKey.up when _index > 0:
        _step(press, -1);
      case RemoteKey.down when _index < _count - 1:
        _step(press, 1);
      // Whoever flies to the end with the key held down wants to stop there.
      case RemoteKey.up || RemoteKey.down:
        return press.isRepeat;
      case RemoteKey.channelUp:
        _moveBy(-_rowsOnScreen);
      case RemoteKey.channelDown:
        _moveBy(_rowsOnScreen);
      case RemoteKey.select:
        if (!press.isRepeat) {
          widget.onSelect(_index);
        }
      // While anything plays, the key belongs to that.
      case RemoteKey.play || RemoteKey.playPause when !press.isRepeat && !_session.isAnythingOn:
        widget.onSelect(_index);
      case _:
        return false;
    }
    return true;
  }

  /// Holding the key covers ground faster and faster, in lists where there is ground to cover.
  void _step(RemotePress press, int direction) {
    _heldSteps = press.isRepeat ? _heldSteps + 1 : 0;
    final step = min(
      rowSteps[(_heldSteps ~/ repeatsPerRowStep).clamp(0, rowSteps.length - 1)],
      max(1, _count ~/ _rowsPerStep),
    );
    _isFlying = step > 1;
    _moveBy(direction * step);
  }

  void _moveBy(int rows) {
    _direction = rows < 0 ? -1 : 1;
    _highlight.value = (_index + rows).clamp(0, max(0, _count - 1));
  }

  void _onMoved() {
    _id = widget.songs[_index]?.id;
    if (_index != _pointed) {
      _reveal();
    }
    _arrival?.cancel();
    _arrival = Timer(passingDelay, _onArrival);
    if (_passing?.isActive ?? false) {
      return;
    }

    _passing = Timer(passingDelay, () {});
    _retry();
  }

  void _onArrival() {
    _isFlying = false;
    _retry();
  }

  /// Moving on is also a reason to ask again for what failed.
  void _retry() => _around.forEach(widget.songs.retry);

  void _load() => _around.forEach(widget.songs.ensure);

  /// Where the highlight is, and where it is going.
  List<int> get _around =>
      _isFlying ? [_index] : [_index - _near, _index, _index + _near, _index + _direction * pageSize];

  int get _rowsOnScreen => _scroll.hasClients ? max(1, _scroll.position.viewportDimension ~/ _rowHeight - 1) : 1;

  /// Keeps the highlighted row near the middle, with the heading above it if it has one.
  double _offsetIn(double viewport) {
    final headings = widget.headings.keys.where((index) => index <= _index).length;
    final top = _top + _index * _rowHeight + headings * _headingHeight;
    final middle = top + _rowHeight / 2 - viewport / 2;
    // Whole rows, so that none is cut in half at the top.
    return widget.headings.isEmpty ? _headHeight + ((middle - _headHeight) / _rowHeight).round() * _rowHeight : middle;
  }

  void _reveal() {
    if (_scroll.hasClients) {
      final isFar = (_scroll.target - _scroll.offset).abs() > _scroll.position.viewportDimension;
      _scroll.reveal(duration: isFar ? Duration.zero : scrollDuration);
    }
  }

  void _onFocusChange(bool hasFocus) {
    _hasFocus.value = hasFocus;
    _heldSteps = 0;
  }

  /// Headings make no odds here: there are few, and it is about getting close.
  void _stayInSight() {
    final row = _scroll.lineInSight(_index, extent: _rowHeight, before: _top);
    _point(min(row, max(0, _count - 1)));
  }

  double _extentOf(int index) => _rowHeight + (widget.headings.containsKey(index) ? _headingHeight : 0);

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: _count == 0 ? null : () => widget.onHold(_index),
    onFocusChange: _onFocusChange,
    child: switch (widget.head) {
      _ when _count > 0 => RowWidth(
        padding: _padding.horizontal,
        isFitted: widget.isFitted,
        child: _withPulled(_list()),
      ),
      null => _message(),
      _ => Column(
        children: [
          _head(),
          Expanded(child: _message()),
        ],
      ),
    },
  );

  /// It is the same one with and without songs. What has the remote there does not have it on them.
  Widget _head() => Focus(
    focusNode: _headNode,
    parentNode: Focus.maybeOf(context, createDependency: false),
    child: Measured(key: _headKey, onHeight: (height) => _headHeight = height, child: widget.head!),
  );

  Widget _message() {
    final failure = widget.songs.failure;
    if (failure == null && widget.songs.total == null) {
      return const Center(child: Spinner());
    }

    return ValueListenableBuilder(
      valueListenable: _hasFocus,
      builder: (_, hasFocus, _) => MessagePanel(
        icon: failure == null ? null : AppIcons.error,
        message: failure == null ? widget.emptyMessage ?? t('library_empty') : describeError(failure),
        action: failure == null ? widget.emptyAction?.label : t('try_again'),
        isFocused: hasFocus,
      ),
    );
  }

  Widget _list() => CustomScrollView(
    controller: _scroll,
    shrinkWrap: widget.isFitted,
    semanticChildCount: _count,
    slivers: [
      if (widget.head != null) SliverToBoxAdapter(child: _head()),
      SliverPadding(
        padding: _padding,
        // Measuring row by row would go through all of a long list, and only headings differ.
        sliver: widget.headings.isEmpty
            ? SliverFixedExtentList.builder(
                itemExtent: _rowHeight,
                addAutomaticKeepAlives: false,
                itemCount: _count,
                itemBuilder: _buildLine,
              )
            : SliverVariedExtentList.builder(
                itemExtentBuilder: (index, _) => index < _count ? _extentOf(index) : null,
                addAutomaticKeepAlives: false,
                itemCount: _count,
                itemBuilder: _buildLine,
              ),
      ),
    ],
  );

  Widget _buildLine(BuildContext context, int index) {
    if (_isPulling && index == _index) {
      return const SizedBox();
    }

    final row = _buildRow(index);
    final tappable = Pressable(
      onHighlight: ({required isPointed}) {
        _pointed = isPointed ? index : null;
        _highlight.value = index;
      },
      onPress: () => widget.onSelect(index),
      onHold: () => widget.onHold(index),
      child: switch (widget.taking) {
        final RowTaking taking when _isTouched => TakenRow(taking: taking, index: index, child: row),
        _ => row,
      },
    );
    final heading = widget.headings[index];
    return heading == null
        ? tappable
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: _headingHeight, child: SongHeading(heading)),
              SizedBox(height: _rowHeight, child: tappable),
            ],
          );
  }

  /// The row under the finger lies on the others.
  Widget _withPulled(Widget list) => widget.pull == null
      ? list
      : Stack(
          children: [
            list,
            if (_isPulling)
              ListenableBuilder(
                listenable: _pulled,
                builder: (_, row) => Positioned(
                  top: _pulled.top ?? 0,
                  left: _padding.left,
                  right: _padding.right,
                  height: _rowHeight,
                  child: row!,
                ),
                child: IgnorePointer(child: _buildRow(_index)),
              ),
          ],
        );

  Widget _buildRow(int index) {
    final song = widget.songs[index];
    final row = switch (widget.chosen) {
      final ChosenTitles chosen when song != null => Observe(
        chosen.titles,
        builder: (_, _) => _buildSong(song, index, isChosen: chosen.isOn ? chosen.has(song) : null),
      ),
      _ => _buildSong(song, index),
    };
    return _isTouched
        ? RowTools(
            extent: _rowHeight,
            onMore: () => widget.onHold(index),
            grip: widget.pull == null ? null : RowGrip(row: _pulled, index: index),
            child: row,
          )
        : row;
  }

  Widget _buildSong(BaseItemDto? song, int index, {bool? isChosen}) => _Lit(
    index: index,
    highlight: _highlight,
    hasFocus: _hasFocus,
    builder: ({required isFocused}) => SongRow(
      song: song,
      number: widget.isNumbered ? song?.indexNumber ?? index + 1 : null,
      hasArtist: widget.hasArtists,
      hasAlbum: widget.hasAlbums,
      hasTools: _isTouched,
      // Two things under a finger leave a small page no room for it.
      hasLength: !(_isTouched && widget.pull != null && Room.of(context).isTight),
      isFocused: isFocused,
      isMoving: index == widget.movingIndex,
      isLifted: _isPulling && index == _index,
      isPlaying: widget.playingIndex == null
          ? song != null && song.id == _music.song.value?.id
          : index == widget.playingIndex,
      isChosen: isChosen,
    ),
  );
}

/// Above some songs of a list, such as those of a disc.
class SongHeading extends StatelessWidget {
  const SongHeading(this.title, {super.key});

  static double heightOf(BuildContext context) => 46 * RoomText.growthOf(context);

  final String title;

  @override
  Widget build(BuildContext context) => Container(
    alignment: AlignmentDirectional.bottomStart,
    padding: const EdgeInsetsDirectional.only(start: SongRow.inset, bottom: 8),
    child: Text(title, style: TextStyles.label.copyWith(color: Palette.textMuted)),
  );
}

/// Builds again only when the highlight comes to this row or leaves it.
class _Lit extends StatefulWidget {
  const _Lit({required this.index, required this.highlight, required this.hasFocus, required this.builder});

  final int index;
  final ValueListenable<int> highlight;
  final ValueListenable<bool> hasFocus;
  final Widget Function({required bool isFocused}) builder;

  @override
  State<_Lit> createState() => _LitState();
}

class _LitState extends State<_Lit> {
  late Listenable _source = _newSource();
  late bool _isFocused = _check();

  Listenable _newSource() => Listenable.merge([widget.highlight, widget.hasFocus]);

  bool _check() => widget.hasFocus.value && widget.highlight.value == widget.index;

  @override
  void initState() {
    super.initState();
    _source.addListener(_onChange);
  }

  @override
  void didUpdateWidget(_Lit old) {
    super.didUpdateWidget(old);
    _source.removeListener(_onChange);
    _source = _newSource()..addListener(_onChange);
    _isFocused = _check();
  }

  @override
  void dispose() {
    _source.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (_check() != _isFocused) {
      setState(() => _isFocused = !_isFocused);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(isFocused: _isFocused);
}

class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.isFocused,
    required this.isPlaying,
    this.isMoving = false,
    this.isLifted = false,
    this.hasTools = false,
    this.hasLength = true,
    this.number,
    this.hasArtist = true,
    this.hasAlbum = false,
    this.isChosen,
  });

  static const inset = 16.0;
  static const _cover = Size.square(42);
  static const _still = Size(75, 42);
  static const _tightNumber = 28.0;

  /// Null while it is still loading.
  final BaseItemDto? song;
  final bool isFocused;
  final bool isPlaying;
  final bool isMoving;

  /// Whether a finger pulls it to another place.
  final bool isLifted;

  /// Whether fingers have a button after it.
  final bool hasTools;
  final bool hasLength;

  /// Null shows the cover.
  final int? number;
  final bool hasArtist;
  final bool hasAlbum;

  /// Null while nobody chooses among the songs.
  final bool? isChosen;

  bool get _isVideo => song?.mediaType == MediaType.video;

  Size get _picture => _isVideo ? _still : _cover;

  @override
  Widget build(BuildContext context) {
    final song = this.song;
    final room = Room.of(context);
    final color = isFocused ? Palette.onFocus : (isPlaying ? Palette.accent : Palette.text);
    final faint = TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : Palette.textMuted);
    // On a small page numbers take no more room than they need.
    final isTight = room.isTight && number != null;
    return Semantics(
      button: true,
      selected: isPlaying,
      checked: isChosen,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: EdgeInsetsDirectional.only(start: inset, end: hasTools ? 2 : inset),
        decoration: BoxDecoration(
          color: switch (this) {
            SongRow(isFocused: true) => Palette.focus,
            SongRow(isLifted: true) => Palette.surfaceRaised,
            SongRow(isChosen: true) => Palette.surface,
            _ => Palette.clear,
          },
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: song == null
            ? const _LoadingRow()
            : Row(
                children: [
                  SizedBox(width: isTight ? _tightNumber : _picture.width, child: _start(song, faint)),
                  SizedBox(width: isTight ? 12 : 16),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _line(song.name ?? '', TextStyles.label.copyWith(color: color)),
                        if (_describe(song, hasAlbum: hasAlbum && !room.isAmple) case final String detail)
                          _line(detail, faint),
                      ],
                    ),
                  ),
                  if (hasAlbum && room.isAmple)
                    Container(
                      width: 330,
                      padding: const EdgeInsetsDirectional.only(start: 24),
                      child: _line(song.album ?? '', faint),
                    ),
                  if (isMoving || !_isVideo && (song.isFavorite || !room.isTight))
                    SizedBox(
                      width: room.isTight ? 30 : 44,
                      child: isMoving || song.isFavorite
                          ? Icon(
                              isMoving ? AppIcons.move : AppIcons.favorite,
                              size: 18,
                              color: isFocused ? Palette.onFocus : Palette.textMuted,
                            )
                          : null,
                    ),
                  HereSign(
                    song.id,
                    color: isFocused ? Palette.onFocus : Palette.accent,
                    padding: const EdgeInsetsDirectional.only(start: 8),
                  ),
                  if (!_isVideo && hasLength && !(room.isTight && RoomText.isLarge(context)))
                    Container(
                      width: room.isTight ? null : 60,
                      padding: EdgeInsetsDirectional.only(start: room.isTight ? 10 : 0),
                      child: Text(
                        song.runtime == null ? '' : formatClock(song.runtime!),
                        textAlign: TextAlign.end,
                        style: faint.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  /// Who made a song, and for an episode which one it is. It [hasAlbum] as well where that has no column of its own.
  String? _describe(BaseItemDto song, {required bool hasAlbum}) => switch (song.type) {
    BaseItemKind.episode => [?song.episodeCode, ?song.seriesName].join(' · '),
    _ when _isVideo => captionAnywhere(song).detail,
    _ => switch ([if (hasArtist) song.artistLine, if (hasAlbum) ?song.album].where((part) => part.isNotEmpty)) {
      final parts when parts.isNotEmpty => parts.join(' · '),
      _ => null,
    },
  };

  Widget _line(String text, TextStyle style) => Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _start(BaseItemDto song, TextStyle faint) {
    if (isChosen case final bool isChosen) {
      return Center(child: ChoiceMark(isChosen: isChosen));
    }

    final mark = Icon(AppIcons.playing, size: 24, color: isFocused ? Palette.onFocus : Palette.accent);
    if (number != null) {
      return Center(child: isPlaying ? mark : Text('$number', style: faint.copyWith(fontSize: 17)));
    }

    return Center(
      child: isPlaying
          ? mark
          : ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox.fromSize(
                size: _picture,
                child: ArtworkImage(
                  artwork: _isVideo ? song.wide : song.poster,
                  width: _picture.width,
                  icon: _isVideo ? AppIcons.movie : AppIcons.music,
                ),
              ),
            ),
    );
  }
}

/// Holds the place of a song that is still loading.
class _LoadingRow extends StatelessWidget {
  const _LoadingRow();

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Container(
      margin: const EdgeInsetsDirectional.only(start: 58),
      width: 260,
      height: 12,
      decoration: BoxDecoration(color: Palette.surfaceRaised, borderRadius: BorderRadius.circular(6)),
    ),
  );
}
