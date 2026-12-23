import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/library.dart';
import '../ports.dart';
import '../remote_file.dart';
import 'book_exception.dart';
import 'book_preferences.dart';
import 'comic.dart';
import 'epub.dart';
import 'reading_facts.dart';
import 'reading_report.dart';
import 'zip_archive.dart';

/// A book that has been opened, by how it is read.
sealed class OpenBook {
  const OpenBook();
}

class OpenText extends OpenBook {
  const OpenText(this.epub);

  final Epub epub;
}

class OpenComic extends OpenBook {
  const OpenComic(this.comic);

  final Comic comic;
}

/// Everything about books that is not the same as for films.
class Books {
  Books({
    required JellyfinClient client,
    required Library library,
    required FileReader files,
    required Logger logger,
    required bool Function() isPlayerBusy,
    required bool Function() isUnnoted,
    required DateTime Function() now,
    required this.preferences,
  }) : _client = client,
       _library = library,
       _files = files,
       _logger = logger,
       _isPlayerBusy = isPlayerBusy,
       _isUnnoted = isUnnoted,
       _now = now;

  static const _comics = {'cbz', 'cbr', 'cb7', 'cbt'};

  final JellyfinClient _client;
  final Library _library;
  final FileReader _files;
  final Logger _logger;
  final bool Function() _isPlayerBusy;
  final bool Function() _isUnnoted;
  final DateTime Function() _now;

  /// How this person likes to read.
  final BookPreferences preferences;

  /// Comics often carry the wrong name for how they are packed, so those are looked into.
  ///
  /// Throws [BookException] when it cannot be read, and [ApiException] when it cannot be fetched.
  Future<OpenBook> open(BaseItemDto item) async {
    final isText = item.fileExtension == 'epub';
    if (!isText && !_comics.contains(item.fileExtension)) {
      throw BookException(BookProblem.unsupported, 'No reader for "${item.fileExtension}"');
    }

    final file = await RemoteFile.open(_files, () => _addressOf(item), client: _client);
    final start = await file.read(0, file.length < _markLength ? file.length : _markLength);
    if (!ZipArchive.isZip(start)) {
      throw BookException(isText ? BookProblem.damaged : BookProblem.unsupported, 'Not a zip file');
    }

    final archive = await ZipArchive.open(file);
    return isText ? OpenText(await Epub.open(archive)) : OpenComic(await Comic.open(archive));
  }

  ReadingReport report(BaseItemDto item) => ReadingReport(
    client: _client,
    logger: _logger,
    item: item,
    isPlayerBusy: _isPlayerBusy,
    isUnnoted: _isUnnoted(),
    now: _now,
    onClosed: _library.markChanged,
  );

  /// The next issue of a comic, or the next book of a series.
  Future<BaseItemDto?> getNext(BaseItemDto item) async {
    final volumes = await _library.getVolumes(item);
    final index = volumes.indexWhere((other) => other.id == item.id);
    return volumes.elementAtOrNull(index + 1);
  }

  static const _markLength = 8;

  Uri _addressOf(BaseItemDto item) => _client.library.getFileUri(itemId: item.id!);
}
