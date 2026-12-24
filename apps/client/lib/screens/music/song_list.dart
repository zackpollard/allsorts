import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/edges.dart';
import '../../components/highlight_scroll.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/message_panel.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/spinner.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/mouse.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';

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
  });

  static double rowHeightOf(BuildContext context) => 58 * RoomText.growthOf(context);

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

  @override
  State<SongList> createState() => _SongListState();
}

class _SongListState extends State<SongList> {
  /// Rows around the highlight that have to be there soon.
  static const _near = 20;

  /// Lists shorter than this many rows are moved through one by one.
  static const _rowsPerStep = 50;

  late final MusicPlayer _music = SessionScope.of(context).music;
  late final QueuePlayer _player = SessionScope.of(context).player;
  late final void Function() _stop;
  late void Function() _stopSongs;
  late final _scroll = HighlightScroll(
    _offsetIn,
    extentOf: () => _rowHeight,
    onHand: Mouse.follow(context, _stayInSight),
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

  /// The song that the mouse brought the highlight to. The list stays where it is for that.
  int? _pointed;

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
    _measure();
  }

  void _measure() {
    _rowHeight = SongList.rowHeightOf(context);
    _headingHeight = 46 * RoomText.growthOf(context);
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
    _passing?.cancel();
    _arrival?.cancel();
    _stop();
    _stopSongs();
    _highlight.removeListener(_onMoved);
    _ownHighlight.dispose();
    _hasFocus.dispose();
    _scroll.dispose();
    super.dispose();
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
      // While music plays, the key belongs to that.
      case RemoteKey.play || RemoteKey.playPause when !press.isRepeat && _player.isIdle:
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
    final top = _padding.top + _index * _rowHeight + headings * _headingHeight;
    final middle = top + _rowHeight / 2 - viewport / 2;
    // Whole rows, so that none is cut in half at the top.
    return widget.headings.isEmpty ? (middle / _rowHeight).round() * _rowHeight : middle;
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
    final row = _scroll.lineInSight(_index, extent: _rowHeight, before: _padding.top);
    _pointed = min(row, max(0, _count - 1));
    _highlight.value = _pointed!;
  }

  double _extentOf(int index) => _rowHeight + (widget.headings.containsKey(index) ? _headingHeight : 0);

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    isAutofocused: widget.isAutofocused,
    onPress: _onPress,
    onHold: _count == 0 ? null : () => widget.onHold(_index),
    onFocusChange: _onFocusChange,
    child: _count == 0 ? _message() : RowWidth(padding: _padding.horizontal, child: _list()),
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

  Widget _list() => ListView.builder(
    controller: _scroll,
    padding: _padding,
    // Measuring row by row would go through all of a long list, and only headings differ.
    itemExtent: widget.headings.isEmpty ? _rowHeight : null,
    itemExtentBuilder: widget.headings.isEmpty ? null : (index, _) => _extentOf(index),
    addAutomaticKeepAlives: false,
    itemCount: _count,
    itemBuilder: (context, index) {
      final song = widget.songs[index];
      final row = _Lit(
        index: index,
        highlight: _highlight,
        hasFocus: _hasFocus,
        builder: ({required isFocused}) => SongRow(
          song: song,
          number: widget.isNumbered ? song?.indexNumber ?? index + 1 : null,
          hasArtist: widget.hasArtists,
          hasAlbum: widget.hasAlbums,
          isFocused: isFocused,
          isMoving: index == widget.movingIndex,
          isPlaying: widget.playingIndex == null
              ? song != null && song.id == _music.song.value?.id
              : index == widget.playingIndex,
        ),
      );
      final tappable = Pressable(
        onHighlight: ({required isPointed}) {
          _pointed = isPointed ? index : null;
          _highlight.value = index;
        },
        onPress: () => widget.onSelect(index),
        onHold: () => widget.onHold(index),
        child: row,
      );
      final heading = widget.headings[index];
      return heading == null
          ? tappable
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: _headingHeight,
                  alignment: AlignmentDirectional.bottomStart,
                  padding: const EdgeInsetsDirectional.only(start: SongRow.inset, bottom: 8),
                  child: Text(heading, style: TextStyles.label.copyWith(color: Palette.textMuted)),
                ),
                SizedBox(height: _rowHeight, child: tappable),
              ],
            );
    },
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
    this.number,
    this.hasArtist = true,
    this.hasAlbum = false,
  });

  static const inset = 16.0;
  static const _cover = Size.square(42);
  static const _still = Size(75, 42);

  /// Null while it is still loading.
  final BaseItemDto? song;
  final bool isFocused;
  final bool isPlaying;
  final bool isMoving;

  /// Null shows the cover.
  final int? number;
  final bool hasArtist;
  final bool hasAlbum;

  bool get _isVideo => song?.mediaType == MediaType.video;

  Size get _picture => _isVideo ? _still : _cover;

  @override
  Widget build(BuildContext context) {
    final song = this.song;
    final color = isFocused ? Palette.onFocus : (isPlaying ? Palette.accent : Palette.text);
    final faint = TextStyles.small.copyWith(color: isFocused ? Palette.surfaceRaised : Palette.textMuted);
    return Semantics(
      button: true,
      selected: isPlaying,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: inset),
        decoration: BoxDecoration(
          color: isFocused ? Palette.focus : Palette.clear,
          borderRadius: BorderRadius.circular(Sizes.radius),
        ),
        child: song == null
            ? const _LoadingRow()
            : Row(
                children: [
                  SizedBox(width: _picture.width, child: _start(song, faint)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _line(song.name ?? '', TextStyles.label.copyWith(color: color)),
                        if (_describe(song) case final String detail) _line(detail, faint),
                      ],
                    ),
                  ),
                  if (hasAlbum)
                    Container(
                      width: 330,
                      padding: const EdgeInsetsDirectional.only(start: 24),
                      child: _line(song.album ?? '', faint),
                    ),
                  if (isMoving || !_isVideo)
                    SizedBox(
                      width: 44,
                      child: isMoving || song.isFavorite
                          ? Icon(
                              isMoving ? AppIcons.move : AppIcons.favorite,
                              size: 18,
                              color: isFocused ? Palette.onFocus : Palette.textMuted,
                            )
                          : null,
                    ),
                  if (!_isVideo)
                    SizedBox(
                      width: 60,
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

  /// Who made a song, and for an episode which one it is.
  String? _describe(BaseItemDto song) => switch (song.type) {
    BaseItemKind.episode => [?song.episodeCode, ?song.seriesName].join(' · '),
    _ when _isVideo => captionAnywhere(song).detail,
    _ => hasArtist && song.artistLine.isNotEmpty ? song.artistLine : null,
  };

  Widget _line(String text, TextStyle style) => Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _start(BaseItemDto song, TextStyle faint) {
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
