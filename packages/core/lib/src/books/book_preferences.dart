import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';
import '../preferences.dart';

enum TextSize { small, medium, large, larger, largest }

enum PageColours { dark, sepia, light }

/// How the pages of a comic fill the screen.
enum ComicView { page, spread, width }

enum ReadingDirection { leftToRight, rightToLeft }

/// How one person likes to read.
class BookPreferences {
  BookPreferences(this._store, this._accountId)
    : textSize = Setting.choice(_store, '$_accountId/text_size', TextSize.values, initial: TextSize.medium),
      colours = Setting.choice(_store, '$_accountId/page_colours', PageColours.values, initial: PageColours.dark),
      hasTwoColumns = Setting.flag(_store, '$_accountId/two_columns', initial: true),
      comicView = Setting.wish(_store, '$_accountId/comic_view', ComicView.values);

  final KeyValueStore _store;
  final String _accountId;
  final Setting<TextSize> textSize;
  final Setting<PageColours> colours;

  /// Two pages of text side by side, as in an open book.
  final Setting<bool> hasTwoColumns;

  /// Null until somebody chooses, see [comicViewOn].
  final Setting<ComicView?> comicView;

  /// How comics are shown: as someone wants it, or else as an open book where the device [hasTwoPages], such as a tablet on
  /// its side.
  ComicView comicViewOn({required bool hasTwoPages}) =>
      comicView.value ?? (hasTwoPages ? ComicView.spread : ComicView.page);

  /// Large text needs the whole width of the screen.
  static const _largestInColumns = TextSize.large;

  bool get canHaveColumns => textSize.value.index <= _largestInColumns.index;

  int get columns => hasTwoColumns.value && canHaveColumns ? 2 : 1;

  /// Which way a comic is read. Few say so themselves, so a choice counts for the whole series.
  Setting<ReadingDirection> directionOf(BaseItemDto item, {required ReadingDirection initial}) => Setting.choice(
    _store,
    '$_accountId/direction/${item.seriesId ?? item.seriesName ?? item.parentId ?? item.id}',
    ReadingDirection.values,
    initial: initial,
  );
}
