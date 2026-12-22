import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../library/library.dart';
import '../library/paged_list.dart';
import '../ports.dart';
import 'book_exception.dart';
import 'comic.dart';
import 'epub.dart';
import 'reading_facts.dart';
import 'reading_report.dart';
import 'remote_file.dart';
import 'zip_archive.dart';

enum BookFormat { text, comic, pdf, other }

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

enum BookShelfKind { continueReading, continueListening, latest }

class BookShelf {
  const BookShelf({required this.kind, required this.items});

  final BookShelfKind kind;
  final List<BaseItemDto> items;
}

/// Everything about books that is not the same as for films.
class Books {
  Books({
    required JellyfinClient client,
    required Library library,
    required FileReader files,
    required Logger logger,
    required bool Function() isPlayerBusy,
  }) : _client = client,
       _library = library,
       _files = files,
       _logger = logger,
       _isPlayerBusy = isPlayerBusy;

  static const _kinds = [BaseItemKind.book, BaseItemKind.audioBook];
  static const _images = [ImageType.primary, ImageType.thumb];
  static const _comics = {'cbz', 'cbr', 'cb7', 'cbt'};

  final JellyfinClient _client;
  final Library _library;
  final FileReader _files;
  final Logger _logger;
  final bool Function() _isPlayerBusy;

  /// Comics often carry the wrong name for how they are packed, so those are looked into.
  Future<BookFormat> identify(BaseItemDto item) async {
    final extension = item.fileExtension;
    if (extension == 'epub') {
      return BookFormat.text;
    }

    if (extension == 'pdf') {
      return BookFormat.pdf;
    }

    if (!_comics.contains(extension)) {
      return BookFormat.other;
    }

    return ZipArchive.isZip(await _readStart(item)) ? BookFormat.comic : BookFormat.other;
  }

  /// Throws [BookException] when it cannot be read, and [ApiException] when it cannot be fetched.
  Future<OpenBook> open(BaseItemDto item) async {
    final isText = item.fileExtension == 'epub';
    if (!isText && !_comics.contains(item.fileExtension)) {
      throw BookException(BookProblem.unsupported, 'No reader for "${item.fileExtension}"');
    }

    final file = await RemoteFile.open(_files, _addressOf(item), authorization: _client.authorization);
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
    onClosed: _library.markChanged,
  );

  PagedList<BaseItemDto> getAuthors(BaseItemDto view) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async => _page(
      await _client.person.getPersons(
        parentId: view.id,
        personTypes: [PersonKind.author.value],
        enableImageTypes: _images,
        startIndex: start,
        limit: limit,
      ),
    ),
  );

  PagedList<BaseItemDto> getGenres(BaseItemDto view) => PagedList(
    pageSize: pageSize,
    load: (start, limit) async => _page(
      await _client.genre.getGenres(
        parentId: view.id,
        includeItemTypes: _kinds,
        sortBy: [ItemSortBy.sortName],
        enableImageTypes: _images,
        startIndex: start,
        limit: limit,
      ),
    ),
  );

  /// What to carry on with, and what is new. Leaves out what is empty.
  Future<List<BookShelf>> getSuggestions(BaseItemDto view) async {
    Future<List<BaseItemDto>> resume(MediaType type, BaseItemKind kind) async => (await _client.library.getResumeItems(
      parentId: view.id,
      mediaTypes: [type],
      includeItemTypes: [kind],
      enableImageTypes: _images,
      limit: shelfLimit,
    )).items;

    final (reading, listening, latest) = await (
      resume(MediaType.book, BaseItemKind.book),
      resume(MediaType.audio, BaseItemKind.audioBook),
      _client.library.getLatestMedia(parentId: view.id, enableImageTypes: _images, limit: shelfLimit),
    ).wait;
    return [
      for (final (kind, items) in [
        (BookShelfKind.continueReading, reading),
        (BookShelfKind.continueListening, listening),
        (BookShelfKind.latest, latest),
      ])
        if (items.isNotEmpty) BookShelf(kind: kind, items: items),
    ];
  }

  /// The book after this one in the same folder, such as the next issue of a comic.
  Future<BaseItemDto?> getNext(BaseItemDto item) async {
    if (item.parentId == null) {
      return null;
    }

    final neighbours = await _client.library.getItems(
      parentId: item.parentId,
      adjacentTo: item.id,
      includeItemTypes: [BaseItemKind.book],
      sortBy: [ItemSortBy.sortName],
      fields: [ItemFields.path, ItemFields.parentId],
    );
    final index = neighbours.items.indexWhere((other) => other.id == item.id);
    return index < 0 ? null : neighbours.items.elementAtOrNull(index + 1);
  }

  /// The files of an audiobook that comes in several, in order. Just the one when it does not.
  Future<List<BaseItemDto>> getParts(BaseItemDto item) async {
    if (item.parentId == null || item.album == null) {
      return [item];
    }

    final files = await _client.library.getItems(
      parentId: item.parentId,
      includeItemTypes: [BaseItemKind.audioBook],
      sortBy: [ItemSortBy.sortName],
      enableImageTypes: _images,
      limit: queueLimit,
    );
    final parts = [...files.items.where((other) => other.album == item.album)];
    return parts.any((part) => part.id == item.id) ? parts : [item];
  }

  static const _markLength = 8;

  Uri _addressOf(BaseItemDto item) => _client.library.getFileUri(itemId: item.id!);

  Future<Uint8List> _readStart(BaseItemDto item) async =>
      (await _files.read(_addressOf(item), authorization: _client.authorization, start: 0, end: _markLength)).bytes;

  ({List<BaseItemDto> items, int total}) _page(BaseItemDtoQueryResult result) =>
      (items: result.items, total: result.totalRecordCount ?? result.items.length);
}
