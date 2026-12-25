import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/option_menu.dart';
import '../../components/page_hand.dart';
import '../../components/page_turner.dart';
import '../../components/picture_keeper.dart';
import '../../components/setting_list.dart';
import '../../components/sight_listener.dart';
import '../../components/spinner.dart';
import '../../components/zoom_hint.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'book_picture.dart';
import 'comic_page.dart';
import 'page_look.dart';
import 'place_bar.dart';
import 'reader_frame.dart';

/// Shows a comic page by page. [reading] is open already.
class ComicReader extends StatefulWidget {
  const ComicReader({super.key, required this.item, required this.reading});

  final BaseItemDto item;
  final ComicReading reading;

  @override
  State<ComicReader> createState() => _ComicReaderState();
}

class _ComicReaderState extends State<ComicReader> {
  /// How much larger a page is unpacked to look at it closely.
  static const _closer = 2;

  /// Pages one press passes, by how long the key has been held.
  static const _strides = [1, 2, 5];

  late final Books _books = SessionScope.of(context).books;
  late final ReadingReport _report = _books.report(widget.item, isFinished: () => _isReadUpTo && _reading.isAtEnd);
  late final Setting<ReadingDirection> _readingDirection = _books.preferences.directionOf(
    widget.item,
    initial: _reading.comic.isRightToLeft ? ReadingDirection.rightToLeft : ReadingDirection.leftToRight,
  );
  late final List<void Function()> _stops;
  late final SightListener _sight;
  final _keeper = PictureKeeper();

  /// Why pages could not be loaded.
  final _problems = <int, PictureProblem>{};

  int _direction = 1;
  bool _isAnimated = false;

  /// Whether the page was read up to, and not just looked at from further away.
  bool _isReadUpTo = false;
  PictureZoom? _zoom;

  /// Whether a finger moves the page, or a part of it.
  bool _isHeld = false;

  /// What a page has to fit into, in pixels.
  ({int width, int height}) _box = (width: 1920, height: 1080);

  /// The page someone has got to while the key is held. Nothing loads until it is let go.
  int? _rushTo;
  int _held = 0;
  Timer? _rest;
  Timer? _retry;
  int _attempt = 0;

  /// What the last attempt was for.
  List<BookPicture> _wanted = const [];

  ComicReading get _reading => widget.reading;

  ComicPlace get _place => _reading.place.value!;

  TextDirection get _textDirection =>
      _readingDirection.value == ReadingDirection.rightToLeft ? TextDirection.rtl : TextDirection.ltr;

  /// Whether the page is gone down bit by bit.
  bool get _isLong => _place.width != null;

  @override
  void initState() {
    super.initState();
    _stops = [
      _reading.place.listen((_) => _onPlace()),
      _books.preferences.comicView.listen((_) => _fit()),
      _readingDirection.listen((_) => setState(() {})),
    ];
    _sight = SightListener(ServicesScope.of(context).platform, onShow: () => _keeper.renew(context));
    _report.moveTo(pageTicks(_place.page));
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? unawaited(_load()) : null);
  }

  bool get _isInHand => Hands.canTouch(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isInHand) {
      final Size(:width, :height) = View.of(context).physicalSize;
      _box = (width: width.round(), height: height.round());
    }
    final screen = MediaQuery.sizeOf(context);
    _zoom = _zoom?.turned(screenWidth: screen.width, screenHeight: screen.height);
    _fit();
  }

  ComicView get _view =>
      _books.preferences.comicViewOn(hasTwoPages: _isInHand && PageLook.canHaveColumnsOn(MediaQuery.sizeOf(context)));

  /// Shows as much together as the screen has room for.
  void _fit() => unawaited(_reading.fit(screenRatio: MediaQuery.sizeOf(context).aspectRatio, view: _view));

  @override
  void dispose() {
    _attempt++;
    for (final stop in _stops) {
      stop();
    }
    _sight.dispose();
    _rest?.cancel();
    _retry?.cancel();
    _keeper.dispose();
    unawaited(_report.close());
    super.dispose();
  }

  void _onPlace() {
    _report.moveTo(pageTicks(_place.page));
    setState(() => _zoom = null);
    final pages = _pagesOnScreen;
    final isHere = pages.every((page) => _keeper.getSize(page) != null);
    // Large pages do not all fit in memory together, so on the way down one of them the others would be loaded again.
    if (!isHere || !listEquals(pages, _wanted)) {
      unawaited(_load());
    }
  }

  BookPicture _pictureOf(int page, PictureBox box) =>
      BookPicture(book: _reading.comic, name: page, read: () => _reading.comic.getPage(page), box: box);

  BookPicture _pageOf(int page, {bool? isLong}) =>
      _pictureOf(page, (width: _box.width, height: isLong ?? _isLong ? null : _box.height));

  BookPicture _closePageOf(int page) => _pictureOf(page, (width: _box.width * _closer, height: _box.height * _closer));

  List<BookPicture> get _pagesOnScreen => [for (final page in _place.pages) _pageOf(page)];

  /// Loads the pages on screen, then the ones someone may turn to next.
  Future<void> _load() async {
    final attempt = ++_attempt;
    _retry?.cancel();
    _wanted = _pagesOnScreen;
    final pages = _place.pages;
    final problems = await Future.wait([for (final page in pages) _loadPage(page)]);
    if (attempt != _attempt) {
      return;
    }

    if (problems.contains(PictureProblem.serverAway)) {
      // From the start, because it is not known yet how large the page is.
      _retry = Timer(retryDelay, () => unawaited(_reading.open(_place.page)));
    }
    final ahead = _reading.view == ComicView.spread ? 2 : 1;
    final beside = [
      for (var step = 1; step <= ahead; step++) ...[pages.last + step, pages.first - step],
    ].where((page) => page >= 0 && page < _reading.pageCount);
    _keeper.keepOnly({for (final page in pages.followedBy(beside)) _pageOf(page)});
    for (final page in beside) {
      await _loadPage(page);
      if (attempt != _attempt) {
        return;
      }
    }
  }

  /// Returns what went wrong, or null when it is there.
  Future<PictureProblem?> _loadPage(int page) async {
    final problem = await _keeper.load(context, _pageOf(page));
    if (mounted) {
      setState(() => problem == null ? _problems.remove(page) : _problems[page] = problem);
    }
    return problem;
  }

  Future<bool> _turn(int direction, {required bool isRepeat}) async {
    if (_rushTo != null || isRepeat && !_isLong) {
      _rush(direction);
      return true;
    }

    _direction = direction;
    _isAnimated = !isRepeat;
    _isReadUpTo = true;
    _isHeld = false;
    return _reading.turn(direction);
  }

  /// Shows only the numbers, until the key is let go.
  void _rush(int direction) {
    _held++;
    final stride = _strides[(_held ~/ repeatsPerStride).clamp(0, _strides.length - 1)];
    setState(() => _rushTo = ((_rushTo ?? _place.page) + direction * stride).clamp(0, _reading.pageCount - 1));
    _rest?.cancel();
    _rest = Timer(restDelay, () {
      final page = _rushTo!;
      setState(() => _rushTo = null);
      _held = 0;
      _jump(page);
    });
  }

  void _jump(int page) {
    _isAnimated = false;
    _isReadUpTo = false;
    unawaited(_reading.open(page, isPaired: true));
  }

  bool _onPress(RemotePress press) {
    if (_zoom case final PictureZoom zoom when zoom.isClose) {
      return _onClosePress(press, zoom);
    }

    return false;
  }

  bool _onClosePress(RemotePress press, PictureZoom zoom) {
    switch (press.key) {
      case RemoteKey.left:
        setState(() => _zoom = zoom.move(right: -1));
      case RemoteKey.right:
        setState(() => _zoom = zoom.move(right: 1));
      case RemoteKey.up:
        setState(() => _zoom = zoom.move(down: -1));
      case RemoteKey.down:
        setState(() => _zoom = zoom.move(down: 1));
      case RemoteKey.select when !press.isRepeat:
        _zoomCloser();
      case RemoteKey.select:
        break;
      case _:
        return false;
    }
    return true;
  }

  /// Null for a page that is gone along, and while it is not there.
  PictureZoom? get _nextZoom {
    final sizes = [for (final page in _place.pages) ?_keeper.getSize(_pageOf(page))];
    if (_isLong || _rushTo != null || sizes.length != _place.pages.length) {
      return null;
    }

    final screen = MediaQuery.sizeOf(context);
    return _zoom ??
        PictureZoom(
          // Pages of different sizes are shown equally high.
          pictureWidth: sizes.fold(0, (sum, size) => sum + size.width / size.height),
          pictureHeight: 1,
          screenWidth: screen.width,
          screenHeight: screen.height,
        );
  }

  void _onZoom(PictureZoom zoom, {required bool isHeld}) {
    setState(() {
      _zoom = zoom;
      _isHeld = isHeld;
    });
    if (!zoom.isClose && !isHeld) {
      _zoomOut();
    }
  }

  double _slide(double by, {required bool isHeld}) {
    _isHeld = isHeld;
    _isReadUpTo = _isReadUpTo || by > 0;
    return _reading.slide(by);
  }

  /// Starts where reading the page starts.
  void _zoomCloser() {
    final zoom = _nextZoom;
    if (zoom == null) {
      return;
    }

    _isHeld = false;
    setState(() => _zoom = zoom.closer(x: _textDirection == TextDirection.rtl ? 1 : -1, y: -1));
    if (!_zoom!.isClose) {
      _zoomOut();
    }
  }

  void _zoomOut() {
    setState(() => _zoom = _zoom?.reset());
    for (final page in _place.pages) {
      _keeper.drop(_closePageOf(page));
    }
  }

  Future<void> _showView() => showPanel(
    context,
    title: t('comic_view'),
    builder: (context) => SettingList(
      rows: [
        SettingRow(
          label: t('comic_pages'),
          setting: _books.preferences.comicView,
          detail: () => _describeView(_view),
          onSelect: (context) => unawaited(_chooseView(context)),
        ),
        SettingRow.choice(
          _readingDirection,
          label: t('reading_direction'),
          choices: ReadingDirection.values,
          describe: (direction) => t('reading_direction_${keyOf(direction)}'),
        ),
      ],
    ),
  );

  static String _describeView(ComicView view) => t('comic_pages_${keyOf(view)}');

  /// Marks how they are shown now, also for someone who has never chosen.
  Future<void> _chooseView(BuildContext context) async {
    final chosen = await showOptions(
      context,
      title: t('comic_pages'),
      selected: _view,
      options: [for (final view in ComicView.values) Option(value: view, label: _describeView(view))],
    );
    if (chosen != null) {
      _books.preferences.comicView.value = chosen.value;
    }
  }

  String _describe(int page) =>
      t('page_of', {'number': formatNumber(page + 1), 'total': formatNumber(_reading.pageCount)});

  ComicPicture _show(int page, {required bool isLong, required bool isClose}) {
    final picture = _pageOf(page, isLong: isLong);
    final closer = _closePageOf(page);
    if (isClose) {
      _keeper.keep(closer);
    }
    return ComicPicture(
      picture: picture,
      closer: isClose ? closer : null,
      size: _keeper.getSize(picture),
      problem: switch (_problems[page]) {
        null => null,
        PictureProblem.broken => t('comic_page_broken'),
        PictureProblem.serverAway => t('error_server_unreachable'),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    final isClose = _zoom?.isClose ?? false;
    return ReaderFrame(
      item: widget.item,
      detail: _describe(place.pages.last),
      direction: _textDirection,
      onTurn: _turn,
      isVertical: _isLong,
      onPress: _onPress,
      // Two fingers do that.
      onHold: _isInHand ? null : _zoomCloser,
      ends: (formatNumber(place.pages.last + 1), formatNumber(_reading.pageCount)),
      onBack: isClose ? _zoomOut : null,
      places: BookPlaces(count: _reading.pageCount, current: place.pages.last, describe: _describe, onChoose: _jump),
      actions: (hide) => [
        RowAction(label: t('comic_view'), icon: AppIcons.book, onSelect: () => unawaited(_showView())),
        // Two fingers do that as well, but not everybody has two to spare.
        if (!_isLong)
          RowAction(
            label: t('zoom'),
            icon: AppIcons.zoomIn,
            onSelect: () {
              hide();
              _zoomCloser();
            },
          ),
      ],
      builder: (turn) => Stack(
        fit: StackFit.expand,
        children: [
          if (_rushTo case final int page)
            Center(child: Text(_describe(page), style: TextStyles.display))
          else if (_isInHand)
            PageHand(
              id: place.page,
              direction: _direction,
              textDirection: _textDirection,
              axis: _isLong ? Axis.vertical : Axis.horizontal,
              isAnimated: _isAnimated,
              zoom: _nextZoom,
              onZoom: _onZoom,
              onSlide: _isLong ? _slide : null,
              onTurn: turn,
              pageAt: _buildBeside,
            )
          else
            PageTurner(
              direction: _direction,
              textDirection: _textDirection,
              axis: _isLong ? Axis.vertical : Axis.horizontal,
              isAnimated: _isAnimated,
              child: _buildPlace(place, isShown: true),
            ),
          if (isClose && !_isInHand) const ZoomHint(),
        ],
      ),
    );
  }

  Widget? _buildBeside(int step) {
    if (step == 0) {
      return _buildPlace(_place, isShown: true);
    }

    return switch (_reading.peek(step)) {
      final ComicPlace place => _buildPlace(place, isShown: false),
      null when _reading.hasMore(step) => Center(key: ValueKey('beside $step'), child: const Spinner(size: 64)),
      null => null,
    };
  }

  Widget _buildPlace(ComicPlace place, {required bool isShown}) {
    final isClose = isShown && (_zoom?.isClose ?? false);
    final isLong = place.width != null;
    return switch (place.width) {
      null => ComicSpread(
        key: ValueKey(place.page),
        pages: [for (final page in place.pages) _show(page, isLong: isLong, isClose: isClose)],
        direction: _textDirection,
        zoom: isShown ? _zoom : null,
        isHeld: isShown && _isHeld,
      ),
      final width => ComicStrip(
        key: ValueKey(place.page),
        page: _show(place.page, isLong: isLong, isClose: false),
        width: width,
        top: place.top,
        isHeld: isShown && _isHeld,
      ),
    };
  }
}
