import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../i18n.dart';
import '../../icons.dart';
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
void openBook(BuildContext context, BaseItemDto item, {bool isFromStart = false}) => unawaited(
  Navigator.of(
    context,
  ).push(screenRoute<void>(BookScreen(itemId: item.id!, isFromStart: isFromStart), hasCorner: false)),
);

/// Fetches a book and shows it with the reader for its kind, or says why it cannot be read.
class BookScreen extends StatelessWidget {
  const BookScreen({super.key, required this.itemId, this.isFromStart = false});

  final String itemId;
  final bool isFromStart;

  /// The first page belongs to it, so that a book that cannot be shown is found out here.
  Future<Widget> _load(Session session, {required Size screen, required TextStyle around}) async {
    final item = await session.library.getItem(itemId);
    final books = session.books;
    switch (await books.open(item)) {
      case OpenText(:final epub):
        final look = PageLook(books.preferences, screen: screen, around: around);
        final reading = TextReading(epub, make: pageMaker(epub, look));
        await reading.open(epub.placeAt(isFromStart ? 0 : item.textProgress));
        return TextReader(item: item, reading: reading);
      case OpenComic(:final comic):
        final view = books.preferences.comicView.value;
        final reading = ComicReading(comic, screenRatio: screen.width / screen.height, view: view);
        await reading.open(isFromStart ? 0 : item.page, isPaired: true);
        return ComicReader(item: item, reading: reading);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final screen = MediaQuery.sizeOf(context);
    final around = DefaultTextStyle.of(context).style;
    return ColoredBox(
      color: Palette.black,
      child: LoadView(
        load: () => _load(session, screen: screen, around: around),
        onFailure: (context, error, retry) => switch (_explain(error)) {
          null => ErrorPanel.of(error, onRetry: retry),
          final text => _Unreadable(text: text),
        },
        builder: (context, reader) => reader,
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
        SizedBox(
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
