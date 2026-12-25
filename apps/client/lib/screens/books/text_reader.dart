import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/page_hand.dart';
import '../../components/page_turner.dart';
import '../../components/setting_list.dart';
import '../../components/toasts.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import 'book_picture.dart';
import 'page_layout.dart';
import 'page_look.dart';
import 'place_bar.dart';
import 'reader_frame.dart';
import 'text_page.dart';

/// Shows a book of text page by page. [reading] is open already.
class TextReader extends StatefulWidget {
  const TextReader({super.key, required this.item, required this.reading});

  final BaseItemDto item;
  final TextReading<BookPage> reading;

  @override
  State<TextReader> createState() => _TextReaderState();
}

class _TextReaderState extends State<TextReader> {
  /// Half a percent of the book each.
  static const _steps = 200;
  static const _pictureBox = (width: 1920, height: 1080);

  late final Books _books = SessionScope.of(context).books;
  late final ReadingReport _report = _books.report(widget.item, isFinished: () => _isReadUpTo && _reading.isAtEnd);
  late final List<void Function()> _stops;

  /// What the pages are laid out for. The screen may have changed since then, while the book was loading. What the system
  /// has along its edges comes and goes with the buttons, and moves no text.
  late Size _screen = _reading.page.value!.look.screen;
  TextScaler? _scaler;
  int _direction = 1;
  bool _isAnimated = false;

  /// Whether the page was read up to, and not just looked at from further away.
  bool _isReadUpTo = false;

  TextReading<BookPage> get _reading => widget.reading;

  BookPreferences get _preferences => _books.preferences;

  @override
  void initState() {
    super.initState();
    _stops = [
      _reading.page.listen((_) => _onPage()),
      for (final Observable<Object?> setting in [
        _preferences.textSize,
        _preferences.colours,
        _preferences.hasTwoColumns,
      ])
        setting.listen((_) => _changeLook()),
    ];
    _saveProgress();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screen = MediaQuery.sizeOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    if (screen != _screen || _scaler != null && scaler != _scaler) {
      _screen = screen;
      _changeLook();
    }
    _scaler = scaler;
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    unawaited(_report.close());
    super.dispose();
  }

  void _onPage() {
    setState(() {});
    _saveProgress();
  }

  void _saveProgress() => _report.moveTo(textTicks(_reading.progress));

  void _changeLook() {
    final look = PageLook.of(context, _preferences);
    unawaited(_jump(() => _reading.remake(pageMaker(_reading.book, look))));
  }

  Future<void> _goTo(Future<void> Function() go) {
    _isReadUpTo = false;
    return _jump(go);
  }

  /// Shows a page that does not follow from this one. The page shown stays when that fails.
  Future<void> _jump(Future<void> Function() go) async {
    final services = ServicesScope.of(context);
    _isAnimated = false;
    try {
      await go();
    } on Exception catch (error, stack) {
      services.logger.error('Could not go to another page', error, stack);
      services.toasts.show(Toast(t('page_failed'), icon: AppIcons.error, subject: 'page'));
    }
  }

  Future<bool> _turn(int direction, {required bool isRepeat}) {
    _direction = direction;
    _isAnimated = !isRepeat;
    _isReadUpTo = true;
    return _reading.turn(direction);
  }

  Future<void> _showContents(VoidCallback hide) async {
    final entry = await showOptions(
      context,
      title: t('contents'),
      selected: _reading.heading,
      options: [
        for (final entry in _reading.book.contents)
          Option(value: entry, label: '${'\u2003' * entry.depth}${entry.label}'),
      ],
    );
    if (entry != null && mounted) {
      hide();
      await _goTo(() => _reading.openEntry(entry.value));
    }
  }

  Future<void> _showLook() => showPanel(
    context,
    title: t('text_and_colours'),
    builder: (_) => Observe(
      _preferences.textSize,
      builder: (context, _) => SettingList(
        rows: [
          SettingRow.choice(
            _preferences.textSize,
            label: t('text_size'),
            choices: TextSize.values,
            describe: _describeSize,
          ),
          SettingRow.choice(
            _preferences.colours,
            label: t('page_colours'),
            choices: PageColours.values,
            describe: _describeColours,
          ),
          if (_preferences.canHaveColumns) SettingRow.flag(_preferences.hasTwoColumns, label: t('two_columns')),
        ],
      ),
    ),
  );

  /// Each with a button of its own, as there is room for them.
  List<RowAction> _handActions(VoidCallback hide) => [
    if (_reading.book.contents.isNotEmpty) _contentsAction(hide),
    RowAction(
      label: t('text_size'),
      icon: AppIcons.textSize,
      onSelect: () => unawaited(
        SettingRow.choose(
          context,
          _preferences.textSize,
          label: t('text_size'),
          choices: TextSize.values,
          describe: _describeSize,
        ),
      ),
    ),
    RowAction(
      label: t('page_colours'),
      icon: AppIcons.brightness,
      onSelect: () => unawaited(
        SettingRow.choose(
          context,
          _preferences.colours,
          label: t('page_colours'),
          choices: PageColours.values,
          describe: _describeColours,
        ),
      ),
    ),
    if (PageLook.canHaveColumnsOn(_screen) && _preferences.canHaveColumns)
      RowAction(
        label: t('two_columns'),
        icon: AppIcons.book,
        isOn: _preferences.hasTwoColumns.value,
        onSelect: () => _preferences.hasTwoColumns.value = !_preferences.hasTwoColumns.value,
      ),
  ];

  RowAction _contentsAction(VoidCallback hide) =>
      RowAction(label: t('contents'), icon: AppIcons.contents, onSelect: () => unawaited(_showContents(hide)));

  static String _describeSize(TextSize size) => t('text_size_${keyOf(size)}');

  static String _describeColours(PageColours colours) => t('page_colours_${keyOf(colours)}');

  /// A page counts from its start, but someone who sees the last one has it all.
  double get _shown => _reading.isAtEnd ? 1 : _reading.progress;

  String _describe(double progress, ContentsEntry? heading) => [_formatShare(progress), ?heading?.label].join('  ·  ');

  static String _formatShare(double progress) => t('percent', {'number': (progress * 100).floor()});

  @override
  Widget build(BuildContext context) {
    final page = _reading.page.value!;
    final book = _reading.book;
    final heading = _reading.heading;
    final direction = book.isRightToLeft ? TextDirection.rtl : TextDirection.ltr;
    final isInHand = Hands.canTouch(context);
    return ReaderFrame(
      item: widget.item,
      detail: _describe(_shown, heading),
      direction: direction,
      onTurn: _turn,
      places: BookPlaces(
        count: _steps + 1,
        current: (_shown * _steps).round(),
        describe: (step) => _describe(step / _steps, _reading.headingAt(book.placeAt(step / _steps))),
        onChoose: (step) => unawaited(_goTo(() => _reading.open(book.placeAt(step / _steps)))),
      ),
      ends: (_formatShare(_shown), _describeChapter(heading)),
      actions: (hide) => isInHand
          ? _handActions(hide)
          : [
              if (book.contents.isNotEmpty) _contentsAction(hide),
              RowAction(label: t('text_and_colours'), icon: AppIcons.textSize, onSelect: () => unawaited(_showLook())),
            ],
      builder: (turn) => isInHand
          ? PageHand(
              id: page,
              direction: _direction,
              textDirection: direction,
              isAnimated: _isAnimated,
              onTurn: turn,
              pageAt: (step) => step == 0 ? _buildPage(page, heading, _shown) : _buildBeside(step),
            )
          : PageTurner(
              direction: _direction,
              textDirection: direction,
              isAnimated: _isAnimated,
              child: _buildPage(page, heading, _shown),
            ),
    );
  }

  /// `7 of 19`. Nothing in a book that does not say what is in it.
  String _describeChapter(ContentsEntry? heading) {
    final contents = _reading.book.contents;
    return heading == null ? '' : t('number_of', {'number': contents.indexOf(heading) + 1, 'total': contents.length});
  }

  Widget _buildPage(BookPage page, ContentsEntry? heading, double progress) => TextPageView(
    key: ObjectKey(page),
    page: page,
    heading: heading?.label ?? _reading.book.title ?? widget.item.name ?? '',
    progress: _formatShare(progress),
    getPicture: (picture) => BookPicture(
      book: _reading.book,
      name: picture.path,
      read: () => _reading.book.getPicture(picture.path),
      box: _pictureBox,
    ),
  );

  /// The page that a finger pulls in. While its text is still being laid out it is empty.
  Widget? _buildBeside(int step) => switch (_reading.peek(step)) {
    (:final page, :final place) => _buildPage(
      page,
      _reading.headingAt((chapter: place.chapter, offset: max(page.start, page.end - 1))),
      _reading.book.progressAt(place),
    ),
    null when _reading.hasMore(step) => ColoredBox(key: ValueKey(step), color: _reading.page.value!.look.paints.paper),
    null => null,
  };
}
