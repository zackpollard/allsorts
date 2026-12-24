import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/option_menu.dart';
import '../../components/page_turner.dart';
import '../../components/picture_keeper.dart';
import '../../components/setting_list.dart';
import '../../components/sight_listener.dart';
import '../../components/zoom_hint.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'book_picture.dart';
import 'comic_page.dart';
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
  static const PictureBox _wholeBox = (width: 1920, height: 1080);
  static const PictureBox _closeBox = (width: 3840, height: 2160);
  static const PictureBox _widthBox = (width: 1920, height: null);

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
      _books.preferences.comicView.listen((view) => unawaited(_reading.setView(view))),
      _readingDirection.listen((_) => setState(() {})),
    ];
    _sight = SightListener(ServicesScope.of(context).platform, onShow: () => _keeper.renew(context));
    _report.moveTo(pageTicks(_place.page));
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? unawaited(_load()) : null);
  }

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

  BookPicture _pageOf(int page) => _pictureOf(page, _isLong ? _widthBox : _wholeBox);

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

  /// Starts where reading the page starts.
  void _zoomCloser() {
    final sizes = [for (final page in _place.pages) ?_keeper.getSize(_pageOf(page))];
    if (_isLong || _rushTo != null || sizes.length != _place.pages.length) {
      return;
    }

    final screen = MediaQuery.sizeOf(context);
    final zoom =
        _zoom ??
        PictureZoom(
          // Pages of different sizes are shown equally high.
          pictureWidth: sizes.fold(0, (sum, size) => sum + size.width / size.height),
          pictureHeight: 1,
          screenWidth: screen.width,
          screenHeight: screen.height,
        );
    setState(() => _zoom = zoom.closer(x: _textDirection == TextDirection.rtl ? 1 : -1, y: -1));
    if (!_zoom!.isClose) {
      _zoomOut();
    }
  }

  void _zoomOut() {
    setState(() => _zoom = _zoom?.reset());
    for (final page in _place.pages) {
      _keeper.drop(_pictureOf(page, _closeBox));
    }
  }

  Future<void> _showView() => showPanel(
    context,
    title: t('comic_view'),
    builder: (context) => SettingList(
      rows: [
        SettingRow.choice(
          _books.preferences.comicView,
          label: t('comic_pages'),
          choices: ComicView.values,
          describe: (view) => t('comic_pages_${keyOf(view)}'),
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

  String _describe(int page) =>
      t('page_of', {'number': formatNumber(page + 1), 'total': formatNumber(_reading.pageCount)});

  ComicPicture _show(int page) {
    final picture = _pageOf(page);
    final closer = _pictureOf(page, _closeBox);
    final isClose = _zoom?.isClose ?? false;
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
      onHold: _zoomCloser,
      onBack: isClose ? _zoomOut : null,
      places: BookPlaces(count: _reading.pageCount, current: place.pages.last, describe: _describe, onChoose: _jump),
      actions: (hide) => [
        RowAction(label: t('comic_view'), icon: AppIcons.book, onSelect: () => unawaited(_showView())),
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_rushTo case final int page)
            Center(child: Text(_describe(page), style: TextStyles.display))
          else
            PageTurner(
              direction: _direction,
              textDirection: _textDirection,
              axis: _isLong ? Axis.vertical : Axis.horizontal,
              isAnimated: _isAnimated,
              child: switch (place.width) {
                null => ComicSpread(
                  key: ValueKey(place.page),
                  pages: [for (final page in place.pages) _show(page)],
                  direction: _textDirection,
                  zoom: _zoom,
                ),
                final width => ComicStrip(
                  key: ValueKey(place.page),
                  page: _show(place.page),
                  width: width,
                  top: place.top,
                ),
              },
            ),
          if (isClose) const ZoomHint(),
        ],
      ),
    );
  }
}
