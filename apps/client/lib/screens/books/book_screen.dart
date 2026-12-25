import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/way_back.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'comic_reader.dart';
import 'page_layout.dart';
import 'page_look.dart';
import 'text_reader.dart';

/// Whether it is something to read, for someone who may. The server leaves it to the apps to ask.
bool canReadItem(BuildContext context, BaseItemDto item) =>
    item.type == BaseItemKind.book && SessionScope.of(context).profile.canPlayMedia;

/// Opens a book where it was left.
void openBook(BuildContext context, BaseItemDto item, {bool isFromStart = false}) =>
    unawaited(Navigator.of(context).push(bookRoute(BookScreen(itemId: item.id!, isFromStart: isFromStart))));

/// Fills the screen. The way back comes and goes with the buttons over a page, so the book has it.
Route<void> bookRoute(BookScreen book) => screenRoute(book, hasCorner: false, hasArrow: false);

/// Fetches a book and shows it with the reader for its kind, or says why it cannot be read.
class BookScreen extends StatefulWidget {
  const BookScreen({super.key, required this.itemId, this.isFromStart = false});

  final String itemId;
  final bool isFromStart;

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  /// Whether there is a page to read, which has a way back of its own.
  final _isOpen = ValueNotifier(false);

  @override
  void dispose() {
    _isOpen.dispose();
    super.dispose();
  }

  /// The first page belongs to it, so that a book that cannot be shown is found out here.
  Future<Widget> _load(Session session, {required PageLook look, required bool isInHand}) async {
    final item = await session.library.getItem(widget.itemId);
    final books = session.books;
    final screen = look.screen;
    final reader = switch (await books.open(item)) {
      OpenText(:final epub) => TextReader(
        item: item,
        reading: await _openText(epub, look, from: widget.isFromStart ? 0 : item.textProgress),
      ),
      OpenComic(:final comic) => ComicReader(
        item: item,
        reading: await _openComic(
          comic,
          screen,
          view: books.preferences.comicViewOn(hasTwoPages: isInHand && PageLook.canHaveColumnsOn(screen)),
          isInHand: isInHand,
          from: widget.isFromStart ? 0 : item.page,
        ),
      ),
    };
    if (mounted) {
      _isOpen.value = true;
    }
    return reader;
  }

  static Future<TextReading<BookPage>> _openText(Epub epub, PageLook look, {required double from}) async {
    final reading = TextReading(epub, make: pageMaker(epub, look));
    await reading.open(epub.placeAt(from));
    return reading;
  }

  static Future<ComicReading> _openComic(
    Comic comic,
    Size screen, {
    required ComicView view,
    required bool isInHand,
    required int from,
  }) async {
    final reading = ComicReading(
      comic,
      screenRatio: screen.width / screen.height,
      stripWidth: isInHand ? _handStrip : ComicReading.usualStripWidth,
      view: view,
    );
    await reading.open(from, isPaired: true);
    return reading;
  }

  /// Strips are drawn for it.
  static const _handStrip = 1.0;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final look = PageLook.of(context, session.books.preferences);
    final isInHand = Hands.canTouch(context);
    return ColoredBox(
      color: Palette.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          LoadView(
            load: () => _load(session, look: look, isInHand: isInHand),
            onFailure: (context, error, retry) => switch (_explain(error)) {
              null => ErrorPanel.of(error, onRetry: retry),
              final text => _Unreadable(text: text),
            },
            builder: (context, reader) => reader,
          ),
          ValueListenableBuilder(
            valueListenable: _isOpen,
            builder: (context, isOpen, _) => isOpen ? const SizedBox.shrink() : const PassingArrow(isNeeded: true),
          ),
        ],
      ),
    );
  }

  /// Null when trying again may help.
  static String? _explain(Object error) => switch (error) {
    BookException(problem: BookProblem.damaged) => t('book_damaged'),
    BookException(problem: BookProblem.protected) => t('book_protected'),
    BookException(problem: BookProblem.unsupported) => t('book_unsupported'),
    FileTooLarge() => t('book_too_large'),
    _ => null,
  };
}

class _Unreadable extends StatelessWidget {
  const _Unreadable({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 24,
      children: [
        const Icon(AppIcons.book, size: 56, color: Palette.textMuted),
        PageColumn(
          width: 720,
          child: Text(text, style: TextStyles.heading, textAlign: TextAlign.center),
        ),
        ButtonRow(
          isAutofocused: true,
          actions: [RowAction(label: t('back'), onSelect: () => Navigator.of(context).pop())],
        ),
      ],
    ),
  );
}
