import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/page_turner.dart';
import '../../components/setting_list.dart';
import '../../components/toasts.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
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

  /// What the pages are laid out for. The screen may have changed since then, while the book was loading.
  late Size _screen = _reading.page.value!.look.screen;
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
    if (screen != _screen) {
      _screen = screen;
      _changeLook();
    }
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
    final look = PageLook(_preferences, screen: _screen, around: DefaultTextStyle.of(context).style);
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
            describe: (size) => t('text_size_${keyOf(size)}'),
          ),
          SettingRow.choice(
            _preferences.colours,
            label: t('page_colours'),
            choices: PageColours.values,
            describe: (colours) => t('page_colours_${keyOf(colours)}'),
          ),
          if (_preferences.canHaveColumns) SettingRow.flag(_preferences.hasTwoColumns, label: t('two_columns')),
        ],
      ),
    ),
  );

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
      actions: (hide) => [
        if (book.contents.isNotEmpty)
          RowAction(label: t('contents'), icon: AppIcons.contents, onSelect: () => unawaited(_showContents(hide))),
        RowAction(label: t('text_and_colours'), icon: AppIcons.textSize, onSelect: () => unawaited(_showLook())),
      ],
      child: PageTurner(
        direction: _direction,
        textDirection: direction,
        isAnimated: _isAnimated,
        child: TextPageView(
          key: ObjectKey(page),
          page: page,
          heading: heading?.label ?? book.title ?? widget.item.name ?? '',
          progress: _formatShare(_shown),
          getPicture: (picture) =>
              BookPicture(book: book, name: picture.path, read: () => book.getPicture(picture.path), box: _pictureBox),
        ),
      ),
    );
  }
}
