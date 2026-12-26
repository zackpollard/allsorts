import 'dart:async';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/account.dart';
import '../accounts/profile.dart';
import '../books/reading_facts.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../library/library.dart';
import '../library/library_change.dart';
import '../music/media_tree.dart';
import '../music/music_facts.dart';
import '../playback/capabilities.dart';
import '../playback/device_profile.dart';
import '../playback/title_copy.dart';
import '../playback/titles_here.dart';
import '../playback/track_memory.dart';
import '../portions.dart';
import '../ports.dart';
import '../same_json.dart';
import 'copy_maker.dart';
import 'download_wish.dart';
import 'downloads.dart';
import 'note_teller.dart';
import 'title_files.dart';
import 'title_finder.dart';
import 'watch_note.dart';

/// A title that could be taken along, with all the files there are of it.
typedef OfferedTitle = ({BaseItemDto item, List<TitleFile> files, bool isHere});

/// What taking something along would mean, to be shown before it is done.
class DownloadOffer {
  const DownloadOffer({
    required this.kind,
    required this.titles,
    required this.room,
    this.holder,
    this.parents = const [],
  });

  /// Several, to be shown as one before each is added by itself. A title that is in two of them counts once.
  factory DownloadOffer.sumUp(List<DownloadOffer> offers) => switch (offers) {
    [final only] => only,
    _ => DownloadOffer(
      kind: DownloadKind.whole,
      titles: [
        ...{
          for (final offer in offers)
            for (final title in offer.titles) title.item.id: title,
        }.values,
      ],
      room: offers.map((offer) => offer.room).reduce(min),
    ),
  };

  final DownloadKind kind;
  final List<OfferedTitle> titles;

  /// How many bytes may still be put on this device.
  final int room;
  final BaseItemDto? holder;
  final List<BaseItemDto> parents;

  /// Whether the server lets this person have any of it.
  bool get isAllowed => titles.isEmpty || titles.any((title) => title.item.canDownload ?? true);

  /// How many titles have no file that this device plays, and none that the server makes a copy of. They are left out.
  int get unplayableCount => titles.where((title) => chooseFile(title.files) == null).length;

  /// Why some are left out. Whoever may not have copies made hears of that before anything else.
  CopyRefusal? get refusal {
    final refusals = {
      for (final title in titles)
        if (chooseFile(title.files) == null) ...title.files.map((file) => file.refusal),
    };
    return CopyRefusal.values.where(refusals.contains).firstOrNull;
  }

  /// How many titles come as a copy that the server makes for this device. Then [size] is only a guess.
  int get copyCount => titles.where((title) => chooseFile(title.files)?.copy != null).length;

  /// How many bytes are still to come, with the files that are taken unless someone chooses others.
  int get size => [
    for (final title in titles)
      if (!title.isHere) chooseFile(title.files)?.size ?? 0,
  ].fold(0, (sum, size) => sum + size);
}

/// How far something is that someone wants: titles that are here, and bytes.
typedef DownloadProgress = ({int here, int count, int received, int total, FetchPhase phase, FetchProblem? problem});

/// Titles as they are meant to come, those of which there are files here, and what they belong to, by their IDs.
typedef _Known = ({
  Map<String, BaseItemDto> titles,
  Map<String, List<BaseItemDto>> here,
  Map<String, BaseItemDto> others,
});

/// The order of episodes.
int byNumber(BaseItemDto a, BaseItemDto b) {
  final seasons = (a.parentIndexNumber ?? 0).compareTo(b.parentIndexNumber ?? 0);
  return seasons == 0 ? (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0) : seasons;
}

/// What one person has on this device, or wants to have.
class PersonDownloads implements MediaOnDevice, TitlesHere {
  PersonDownloads({
    required Account account,
    required Downloads downloads,
    required JellyfinClient? Function() newClient,
    required PlaybackCapabilities Function() findCapabilities,
    required ConversionChoices Function() findChoices,
    required int? Function(BaseItemDto item, MediaSourceInfo file) findSound,
    required KeyValueStore store,
    required bool Function() isKnown,
    required Logger logger,
    required DateTime Function() now,
  }) : _account = account,
       _downloads = downloads,
       _newClient = newClient,
       _findCapabilities = findCapabilities,
       _findChoices = findChoices,
       _findSound = findSound,
       _store = store,
       _isKnown = isKnown,
       _logger = logger,
       _now = now,
       _notes = WatchNotes(store: store, accountId: account.id, isKnown: isKnown, now: now);

  final Account _account;
  final Downloads _downloads;
  final JellyfinClient? Function() _newClient;
  final PlaybackCapabilities Function() _findCapabilities;
  final ConversionChoices Function() _findChoices;

  /// The track that the player would begin with. Null for what the server decides.
  final int? Function(BaseItemDto item, MediaSourceInfo file) _findSound;
  final KeyValueStore _store;
  final bool Function() _isKnown;
  final Logger _logger;
  final DateTime Function() _now;
  final WatchNotes _notes;
  final _changes = StreamController<LibraryChange>.broadcast(sync: true);
  Future<void>? _refreshing;

  /// Everything known by its ID, for as long as [Downloads.revision] stays the same.
  ({int revision, _Known known})? _index;

  /// What the server knows better since it was asked or told, for lists to load again.
  Stream<LibraryChange> get changes => _changes.stream;

  /// Oldest first.
  List<DownloadWish> get wishes => _downloads.wishesOf(_account.id);

  bool get hasAny => wishes.isNotEmpty;

  /// How many bytes all of it has so far.
  int get size => {
    for (final wish in wishes)
      for (final title in wish.titles) _nameOf(title): reportOf(title).received,
  }.values.fold(0, (sum, size) => sum + size);

  _Known get _known {
    final revision = _downloads.revision.value;
    if (_index case final index? when index.revision == revision) {
      return index.known;
    }

    final titles = <String, BaseItemDto>{};
    final here = <String, List<BaseItemDto>>{};
    final others = <String, BaseItemDto>{};
    for (final wish in wishes) {
      for (final title in wish.titles) {
        // The same one may be wanted twice, once with a file that is not here yet.
        final isHere = _isHere(title);
        if (!titles.containsKey(title.id) || isHere) {
          titles[title.id!] = title;
        }
        if (isHere) {
          (here[title.id!] ??= []).add(title);
        }
      }
      for (final other in [?wish.holder, ...wish.parents]) {
        others[other.id!] = other;
      }
    }
    final known = (titles: titles, here: here, others: others);
    _index = (revision: revision, known: known);
    return known;
  }

  String _nameOf(BaseItemDto title) => nameOfFile(title, serverId: _account.serverId);

  bool _isHere(BaseItemDto title) => _downloads.isHere(_nameOf(title));

  BaseItemDto _withNote(BaseItemDto title) => switch (_notes[title.id!]) {
    final WatchNote note => BaseItemDto({
      ...title.json,
      'UserData': note.applyTo(title.userData, runtime: title.runTimeTicks).json,
    }),
    null => title,
  };

  /// Everything that plays from here, with what has happened to it here.
  List<BaseItemDto> get titles => [..._known.titles.values.where(_isHere).map(_withNote)];

  /// All that is known of a title, or of what one belongs to. Null when that is nothing.
  BaseItemDto? find(String id) => switch (_known.titles[id]) {
    final BaseItemDto title => _withNote(title),
    null => _known.others[id],
  };

  /// [title] with what has happened to it here, or null when its file is not here.
  BaseItemDto? findHere(BaseItemDto title) => _isHere(title) ? _withNote(title) : null;

  /// What the titles belong to: seasons and series, albums and artists.
  Iterable<BaseItemDto> get parents => _known.others.values;

  bool hasTitle(String id) => _known.titles.containsKey(id);

  FetchReport reportOf(BaseItemDto title) => _downloads.reportOf(_nameOf(title));

  DownloadProgress sumUp(DownloadWish wish) {
    final reports = [for (final title in wish.titles) reportOf(title)];
    int count(FetchPhase phase) => reports.where((report) => report.phase == phase).length;
    final here = count(FetchPhase.done);
    return (
      here: here,
      count: reports.length,
      received: reports.fold(0, (sum, report) => sum + report.received),
      total: [
        for (final (index, report) in reports.indexed)
          report.total ?? sizeOfFile(wish.titles[index].mediaSources.first) ?? report.received,
      ].fold(0, (sum, size) => sum + size),
      phase: switch (reports.length) {
        final count when count == here => FetchPhase.done,
        _ when wish.isPaused => FetchPhase.waiting,
        _ when count(FetchPhase.running) > 0 => FetchPhase.running,
        _ when count(FetchPhase.waiting) > 0 => FetchPhase.waiting,
        _ => FetchPhase.failed,
      },
      problem: wish.isPaused ? null : reports.map((report) => report.problem).nonNulls.firstOrNull,
    );
  }

  /// How it stands with [item], by itself or with what it was chosen with. Null when it is not to be here. Of a series only
  /// the next episodes can be.
  DownloadProgress? progressOf(BaseItemDto item) {
    final own = wishes.where((wish) => wish.item.id == item.id).firstOrNull;
    if (own != null) {
      return sumUp(own);
    }

    final title = _known.titles[item.id];
    if (title == null) {
      return null;
    }

    final FetchReport(:phase, :received, :total, :problem) = reportOf(title);
    return (
      here: phase == FetchPhase.done ? 1 : 0,
      count: 1,
      received: received,
      total: total ?? received,
      phase: phase,
      problem: problem,
    );
  }

  /// How long the rest of [wish] takes, or null while nobody can tell.
  Duration? getTimeLeft(DownloadWish wish) {
    final (:received, :total, here: _, count: _, phase: _, problem: _) = sumUp(wish);
    return _downloads.getTimeLeft(wish.titles.map(_nameOf), missing: total - received);
  }

  /// Asks the server what there is to take. Throws [ApiException] and [PlaceGone].
  Future<DownloadOffer> look(BaseItemDto item, DownloadKind kind) async {
    final finder = _newFinder();
    final titles = await finder.getTitles(item, kind);
    final holder = kind == DownloadKind.title ? null : (await finder.getFacts([item.id!])).firstOrNull ?? item;
    return DownloadOffer(
      kind: kind,
      titles: await _offer(titles, isEachFile: kind == DownloadKind.title),
      room: await _downloads.getRoom(),
      holder: holder,
      parents: await finder.getParents(titles, holder: holder),
    );
  }

  /// The same for several things that somebody chose at once.
  Future<List<DownloadOffer>> lookAll(List<BaseItemDto> items) async => [
    for (final some in portionsOf(items, copiesAskedAtOnce))
      ...await Future.wait([for (final item in some) look(item, DownloadKind.of(item))]),
  ];

  /// Asks the server for copies of what does not play here. [isEachFile] is for when someone may choose among several of
  /// one title. Otherwise the one that plays is enough. [audioIndex] is for one whose sound is known already.
  Future<List<OfferedTitle>> _offer(List<BaseItemDto> titles, {bool isEachFile = false, int? audioIndex}) async {
    final (capabilities, choices) = (_findCapabilities(), _findChoices());
    int? findSound(BaseItemDto title, MediaSourceInfo file) => audioIndex ?? _findSound(title, file);
    final listed = {
      for (final title in titles)
        title: listFiles(title, capabilities, choices: choices, findSound: (file) => findSound(title, file)),
    };
    bool isAsked(List<TitleFile> files, TitleFile file) =>
        !file.canPlay && (isEachFile || !files.any((other) => other.canPlay));
    final asked = [
      for (final MapEntry(key: title, value: files) in listed.entries)
        for (final file in files)
          if (isAsked(files, file)) (title: title, file: file),
    ];
    final maker = asked.isEmpty ? null : await _newMaker();
    final answered = <TitleFile, TitleFile>{};
    while (answered.length < asked.length) {
      await Future.wait([
        for (final (:title, :file) in asked.skip(answered.length).take(copiesAskedAtOnce))
          maker!
              .ask(title, file.source, audioIndex: findSound(title, file.source))
              .then(
                (answer) =>
                    answered[file] = answer.copy == null && canPlayFile(file.source, capabilities, choices: choices)
                    // It has other tracks that can be heard.
                    ? TitleFile(file.source, canPlay: true)
                    : file.withAnswer(answer),
              ),
      ]);
    }
    return [
      for (final MapEntry(key: title, value: files) in listed.entries)
        (
          item: title,
          files: [for (final file in files) answered[file] ?? file],
          isHere: _findSame(title, files) != null,
        ),
    ];
  }

  Future<CopyMaker> _newMaker() async {
    final client = _clientNow;
    return CopyMaker(
      client: client,
      capabilities: _findCapabilities(),
      choices: _findChoices(),
      policy: (await client.user.getCurrentUser()).policy,
      logger: _logger,
    );
  }

  /// Has [offer] brought here. [file] is for a title with several of them. Without one it is the first that plays here, or
  /// a copy of one. [audioIndex] is the track that a copy is to have. [mayCost] is what somebody chose for this alone, see
  /// [DownloadWish.mayCost]. Throws [NoRoomLeft] when there is not even room to write that down, and [ApiException].
  Future<void> add(DownloadOffer offer, {MediaSourceInfo? file, int? audioIndex, bool? mayCost}) async {
    final titles = await _choose(offer.titles, wanted: file, audioIndex: audioIndex);
    if (titles.isEmpty && offer.kind != DownloadKind.next) {
      return;
    }

    await _downloads.put(
      _account.id,
      DownloadWish(
        kind: offer.kind,
        titles: titles,
        addedAt: _now(),
        holder: offer.holder,
        parents: offer.parents,
        mayCost: mayCost,
      ),
      outdated: {
        for (final title in titles)
          if (_isReplacing(title)) _nameOf(title),
      },
    );
  }

  /// Whether what is here under the name of [title] is another file, which the server had before.
  bool _isReplacing(BaseItemDto title) => (_known.here[title.id] ?? const []).any(
    (own) => _nameOf(own) == _nameOf(title) && own.mediaSources.first.size != title.mediaSources.first.size,
  );

  /// Without those that this person may not have, and those that would not play here.
  Future<List<BaseItemDto>> _choose(List<OfferedTitle> titles, {MediaSourceInfo? wanted, int? audioIndex}) async {
    final chosen = <BaseItemDto>[];
    for (final (:item, :files, isHere: _) in titles.where((title) => title.item.canDownload ?? true)) {
      if (_findSame(item, files, wanted: wanted, audioIndex: audioIndex) case final BaseItemDto here) {
        chosen.add(here);
        continue;
      }

      bool canCome(TitleFile file) => file.canCome || file.sounds.contains(audioIndex);
      final file =
          files.where((file) => canCome(file) && wanted != null && file.source.id == wanted.id).firstOrNull ??
          chooseFile(files) ??
          files.where(canCome).firstOrNull;
      if (file == null) {
        continue;
      }

      final TitleFile(:source, :canPlay) = file;
      final copy = await _findCopyWith(item, file, audioIndex: audioIndex);
      if (canPlay || copy != null) {
        chosen.add(await _keep(item, copy?.describe(source) ?? source));
      }
    }
    return chosen;
  }

  /// [item] as it is here, made of one of the [files] that the server has by now. The server may well make another copy of
  /// that today, such as a smaller one for someone who is not at home. That is no reason to have it again. Null when
  /// someone chose another version or other sound than that has.
  BaseItemDto? _findSame(BaseItemDto item, List<TitleFile> files, {MediaSourceInfo? wanted, int? audioIndex}) {
    bool isSame(BaseItemDto title) {
      final own = title.mediaSources.first;
      final file = files
          .map((file) => file.source)
          .where((file) => file.id == own.id && file.size == own.size)
          .firstOrNull;
      final copy = TitleCopy.of(own);
      return file != null &&
          file.id == (wanted?.id ?? file.id) &&
          (copy == null || audioIndex == null || copy.recount(file, before: own).audioIndex == audioIndex);
    }

    return _known.here[item.id]?.reversed.where(isSame).firstOrNull;
  }

  Future<BaseItemDto> _keep(BaseItemDto item, MediaSourceInfo source) async =>
      keepFile(item, source, version: await _findVersion(item, source));

  /// Another copy is made for the sound of another track.
  Future<TitleCopy?> _findCopyWith(BaseItemDto item, TitleFile file, {required int? audioIndex}) async {
    final TitleFile(:source, :copy, :canPlay) = file;
    final isOther = !canPlay && audioIndex != null && audioIndex != copy?.audioIndex;
    return isOther ? (await (await _newMaker()).ask(item, source, audioIndex: audioIndex)).copy ?? copy : copy;
  }

  /// Null for the first one, whose facts are those of the title.
  Future<BaseItemDto?> _findVersion(BaseItemDto item, MediaSourceInfo source) async {
    if (source.id == item.id || item.mediaSources.length < 2) {
      return null;
    }

    try {
      return await _newFinder().getVersion(source.id!);
    } on RequestRejected catch (error) {
      _logger.debug('Nothing known of that version: $error');
      return null;
    }
  }

  /// Has what is missing of [wish] wait, or go on from where it was.
  Future<void> pause(DownloadWish wish, {required bool isPaused}) =>
      _downloads.change(_account.id, wish.key, (wish) => wish.copyWith(isPaused: isPaused));

  /// Whether [wish] may go over networks where every byte costs something.
  Future<void> allowCost(DownloadWish wish, {required bool isAllowed}) =>
      _downloads.change(_account.id, wish.key, (wish) => wish.copyWith(mayCost: isAllowed));

  Future<void> remove(DownloadWish wish) => _drop({wish.key});

  Future<void> removeAll() => _drop({for (final wish in wishes) wish.key});

  Future<void> _drop(Set<String> keys) async {
    await _downloads.drop(_account.id, keys);
    await _forgetOthers();
  }

  /// Whether the server still has to hear of something that this person did.
  bool get hasUntold => _notes.hasUntold;

  /// Whether that is about the title with this [id].
  bool isUntold(String id) => !(_notes[id]?.isTold ?? true);

  /// What was noted of titles that are not here any more, as far as the server knows it.
  Future<void> _forgetOthers() => _notes.keep({..._known.titles.keys});

  /// Those that were watched to the end, which someone may want to have the room of. One that they have seen before and are
  /// in the middle of is still to be seen. Songs and books are none of them: they are kept to be heard again.
  List<BaseItemDto> get watched => [
    ...titles.where(
      (title) => title.isPlayed && title.resumePosition == Duration.zero && !title.isSong && !title.isBook,
    ),
  ];

  /// Those of them that were watched since they were taken along. Someone who takes along what they know wants to see it
  /// once more.
  List<BaseItemDto> get watchedSince {
    final since = <String, DateTime>{};
    for (final wish in wishes) {
      for (final title in wish.titles) {
        since.update(title.id!, (at) => at.isAfter(wish.addedAt) ? at : wish.addedAt, ifAbsent: () => wish.addedAt);
      }
    }
    return [...watched.where((title) => title.userData?.lastPlayedDate?.isAfter(since[title.id]!) ?? false)];
  }

  /// Takes these away, whoever chose them: by themselves, or with a season.
  Future<void> removeTitles(Set<String> ids) async {
    List<BaseItemDto> leave(DownloadWish wish) => [...wish.titles.where((title) => !ids.contains(title.id))];
    bool isOver(DownloadWish wish) => switch (wish.kind) {
      DownloadKind.title => ids.contains(wish.item.id),
      DownloadKind.whole => leave(wish).isEmpty,
      DownloadKind.next => false,
    };
    await _downloads.drop(_account.id, {
      for (final wish in wishes)
        if (isOver(wish)) wish.key,
    });
    for (final wish in wishes) {
      await _downloads.change(_account.id, wish.key, (wish) {
        final left = leave(wish);
        return left.length == wish.titles.length
            ? wish
            : wish.copyWith(titles: left, refused: {...wish.refused, ...ids});
      });
    }
    await _forgetOthers();
  }

  /// Takes down what has happened to a title that is here. See [WatchNotes.change].
  Future<void> note(
    String id,
    WatchNote Function(WatchNote note) change, {
    required bool isTold,
    bool isMoving = false,
  }) async {
    await _notes.change(id, change, isTold: isTold, isMoving: isMoving);
    _downloads.recountUntold();
    final isNext = wishes.any((wish) => wish.kind == DownloadKind.next && wish.titles.any((title) => title.id == id));
    if (isTold && isNext && (_notes[id]?.isPlayed ?? false)) {
      unawaited(refresh());
    }
  }

  /// Tells the server what it has missed, asks what has changed there, and finds the next episodes. To be done whenever
  /// the app comes into view and when the server is back.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    if (_newClient()?.token == null) {
      return;
    }

    try {
      // Also what has happened to titles that were taken away since.
      await _tell();
      if (wishes.isEmpty) {
        return;
      }

      await _renew();
      await _findNext();
    } on ServerUnreachable catch (error) {
      _logger.debug('What is here was not compared: $error');
    } on Exception catch (error, stack) {
      _logger.error('Could not compare what is here', error, stack);
    }
  }

  Future<void> _tell() async {
    final untold = _notes.untold;
    final all = await NoteTeller(client: _newClient()!, logger: _logger, now: _now).tell(untold);
    final told = {
      for (final MapEntry(key: id, value: marks) in all.entries)
        // One that is gone there but still here keeps its note. Nothing else knows it, and the title may come back.
        if (marks != null || !hasTitle(id)) id: marks,
    };
    if (told.isEmpty) {
      return;
    }

    await _setMarks({for (final MapEntry(key: id, value: marks) in told.entries) id: ?marks});
    await _notes.forget({for (final id in told.keys) id: untold[id]!});
    _downloads.recountUntold();
    _changes.add(LibraryChange.marked({...told.keys}));
  }

  /// Writes down what the server knows of each title, where that is news.
  Future<void> _setMarks(Map<String, UserItemDataDto> marks) => _change((title) {
    final own = marks[title.id];
    return own == null || isSameJson(own.json, title.userData?.json)
        ? title
        : BaseItemDto({...title.json, 'UserData': own.json});
  });

  Future<void> _change(BaseItemDto Function(BaseItemDto title) change, {Set<String> outdated = const {}}) async {
    for (final wish in wishes) {
      await _downloads.change(_account.id, wish.key, (wish) {
        final titles = [...wish.titles.map(change)];
        final parents = [...wish.parents.map(change)];
        final isSame = _isSame(titles, wish.titles) && _isSame(parents, wish.parents);
        return isSame ? wish : wish.copyWith(titles: titles, parents: parents);
      }, outdated: outdated);
    }
  }

  /// Takes over the numbers that the tracks of [item] have on the server by now, for a file that is here. It counts anew
  /// when subtitles are put beside a video, and everything here is known by these numbers.
  Future<void> recount(BaseItemDto item) async {
    final counted = [
      for (final wish in wishes)
        ...wish.titles.where((title) => title.id == item.id && !identical(_recount(title, item), title)),
    ];
    if (counted.isEmpty) {
      return;
    }

    try {
      final client = _newClient()!;
      await _change(
        (title) => title.id == item.id ? _recount(title, item) : title,
        outdated: {
          for (final title in counted)
            for (final uri in listSubtitles(client, title)) nameOfCopy(uri, serverId: _account.serverId)!,
        },
      );
    } on Exception catch (error, stack) {
      _logger.error('Could not write down the new tracks', error, stack);
    }
  }

  BaseItemDto _recount(BaseItemDto title, BaseItemDto item) {
    final own = title.mediaSources.first;
    final file = item.mediaSources.where((file) => file.id == own.id && file.size == own.size).firstOrNull;
    if (file == null || !_isHere(title) || _listTracks(file) == _listTracks(own)) {
      return title;
    }

    final counted = TitleCopy.of(own)?.recount(file, before: own).describe(file) ?? file;
    return BaseItemDto({
      ...title.json,
      'MediaSources': [counted.json],
    });
  }

  static String _listTracks(MediaSourceInfo file) => [
    for (final MediaStream(:index, :type, :codec, :language, :path) in file.mediaStreams)
      '$index $type $codec $language $path',
  ].join('\n');

  static bool _isSame(List<BaseItemDto> a, List<BaseItemDto> b) =>
      a.indexed.every((entry) => identical(entry.$2.json, b[entry.$1].json));

  Future<void> _renew() async {
    final (:titles, here: _, :others) = _known;
    final finder = _newFinder();
    final before = {for (final id in titles.keys) id: ?_notes[id]};
    final found = {
      for (final item in await finder.getMarks({...titles.keys, ...others.keys})) item.id!: item,
    };
    await _removeForbidden(titles, found);
    await _setMarks({for (final MapEntry(key: id, value: item) in found.entries) id: ?item.userData});
    await _notes.forget({
      for (final MapEntry(key: id, value: note) in before.entries)
        if (note.isTold && found.containsKey(id)) id: note,
    });
    // One title may be to come twice, with the sound of another track each.
    Iterable<BaseItemDto> listMissing() =>
        wishes.expand((wish) => wish.titles).where((title) => found.containsKey(title.id) && !_isHere(title));
    await _renewFiles([...listMissing()]);
    // The server still knows them, so their files may be there again.
    await _downloads.retry(
      names: {...listMissing().where((title) => reportOf(title).problem == FetchProblem.gone).map(_nameOf)},
    );
  }

  Future<void> _removeForbidden(Map<String, BaseItemDto> titles, Map<String, BaseItemDto> found) async {
    final policy = (await _newClient()!.user.getCurrentUser()).policy;
    final limitKey = '${_account.id}/library_limit';
    final limit = policy?.libraryLimit;
    final isNew = limit != _store.read(limitKey);
    final hidden = isNew && limit != null
        ? await _findHidden([...titles.values.where((title) => found.containsKey(title.id))])
        : const <String>{};
    // With a limit by age, nobody says whether what is missing was deleted or is kept from this person.
    final isMissingKept = policy?.hasAgeLimit ?? false;
    final forbidden = {
      for (final id in titles.keys)
        if (hidden.contains(id) || (found[id] == null ? isMissingKept : found[id]!.canDownload == false)) id,
    };
    if (forbidden.isNotEmpty) {
      _logger.debug('The server no longer allows ${forbidden.length} titles');
      await removeTitles(forbidden);
    }
    if (isNew && _isKnown()) {
      await _store.write(limitKey, limit);
    }
  }

  /// Which of [titles] are in libraries that this person does not see. The server lists them all the same when it is
  /// asked for their IDs, and only refuses each by itself. An album or a season is in one library as a whole.
  Future<Set<String>> _findHidden(List<BaseItemDto> titles) async {
    final together = <String, Set<String>>{};
    for (final title in titles) {
      (together[title.albumId ?? title.seasonId ?? title.id!] ??= {}).add(title.id!);
    }
    final hidden = <String>{};
    for (final ids in together.values) {
      try {
        await _newClient()!.userData.getItemUserData(itemId: ids.first);
      } on RequestRejected catch (error) {
        if (error.statusCode != 404) {
          rethrow;
        }

        hidden.addAll(ids);
      }
    }
    return hidden;
  }

  /// The server may have other files by now for [titles] that are still to come.
  Future<void> _renewFiles(List<BaseItemDto> titles) async {
    if (titles.isEmpty) {
      return;
    }

    final found = {
      for (final item in await _newFinder().getFacts({for (final title in titles) title.id!})) item.id!: item,
    };
    final renewed = <String, BaseItemDto>{};
    for (final own in titles) {
      final item = found[own.id];
      final title = item == null ? null : await _chooseAgain(item, own);
      if (title != null) {
        renewed[_nameOf(own)] = title;
      }
    }
    await _change((title) {
      // What a title belongs to has no file.
      final item = found.containsKey(title.id) ? renewed[_nameOf(title)] : null;
      return item == null || _isHere(title) || isSameJson(item.json, title.json) ? title : item;
    });
  }

  /// [own] with what the server has of [item] by now, or null when that is nothing for this device. A copy of the same file
  /// stays the same one, so that it goes on where it was. No other version takes the place of one that is still there:
  /// someone may have chosen it.
  Future<BaseItemDto?> _chooseAgain(BaseItemDto item, BaseItemDto own) async {
    final before = own.mediaSources.first;
    final file = item.mediaSources.where((file) => file.id == before.id).firstOrNull;
    if (file == null) {
      return (await _choose(await _offer([item]))).firstOrNull;
    }

    final copy = TitleCopy.of(before);
    final audioIndex = findRenumbered(copy?.audioIndex, before: before, after: file);
    if (copy != null &&
        file.size == before.size &&
        audioIndex == copy.audioIndex &&
        reportOf(own).problem != FetchProblem.gone) {
      return _keep(item, copy.describe(file));
    }

    final only = BaseItemDto({
      ...item.json,
      'MediaSources': [file.json],
    });
    final TitleFile(:canCome, copy: other) = (await _offer([only], audioIndex: audioIndex)).single.files.single;
    return canCome ? _keep(item, other?.describe(file) ?? file) : null;
  }

  Future<void> _findNext() async {
    for (final wish in wishes.where((wish) => wish.kind == DownloadKind.next)) {
      final finder = _newFinder();
      final next = await finder.getTitles(wish.holder!, DownloadKind.next, refused: wish.refused);
      final ids = {for (final title in next) title.id};
      final known = {for (final title in wish.titles) title.id};
      final added = await _choose(await _offer([...next.where((title) => !known.contains(title.id))]));
      // Those seen elsewhere before they were here need not come any more.
      bool isWanted(BaseItemDto title) => ids.contains(title.id) || _isHere(title);
      if (added.isEmpty && wish.titles.every(isWanted)) {
        continue;
      }

      final parents = await finder.getParents([...wish.titles.where(isWanted), ...added], holder: wish.holder);
      await _downloads.change(_account.id, wish.key, (wish) {
        final titles = [...wish.titles.where(isWanted), ...added];
        return wish.copyWith(titles: titles..sort(byNumber), parents: parents);
      });
    }
  }

  JellyfinClient get _clientNow =>
      _newClient() ?? (throw const ServerUnreachable('Nobody is signed in', wasHeard: false));

  TitleFinder _newFinder() {
    final client = _clientNow;
    return TitleFinder(
      client: client,
      library: Library(client: client, logger: _logger),
    );
  }

  @override
  ({MediaSourceInfo source, Uri uri})? findFile(String itemId, {String? version, int? audioIndex}) {
    bool isHeard(MediaSourceInfo file) => switch (TitleCopy.of(file)) {
      final TitleCopy copy when audioIndex != null => copy.audioIndex == audioIndex,
      _ => true,
    };
    // The one that somebody wanted last goes first, as in what is known of the title.
    final titles = [
      ...?_known.here[itemId]?.reversed.where((title) => version == null || title.mediaSources.first.id == version),
    ];
    final title = titles.where((title) => isHeard(title.mediaSources.first)).firstOrNull ?? titles.firstOrNull;
    final uri = title == null ? null : _downloads.locate(_nameOf(title));
    return uri == null ? null : (source: title!.mediaSources.first, uri: uri);
  }

  /// The name of what is at [uri] on the server, when there is a copy of that here.
  String? findCopy(Uri uri) {
    final book = findBook(uri);
    final name = switch (book == null ? null : _known.titles[book]) {
      final BaseItemDto title => _nameOf(title),
      null => nameOfCopy(uri, serverId: _account.serverId),
    };
    return name != null && _downloads.isHere(name) ? name : null;
  }

  @override
  Future<List<BaseItemDto>> getTitles() async => [
    for (final wish in wishes)
      if (wish.titles.any((title) => _isHeard(title) && _isHere(title))) wish.item,
  ];

  @override
  Future<List<BaseItemDto>> getSongs(String id) async => [
    ...?wishes
        .where((wish) => wish.item.id == id)
        .firstOrNull
        ?.titles
        .where((title) => _isHeard(title) && _isHere(title))
        .map(_withNote),
  ];

  static bool _isHeard(BaseItemDto title) => title.type == BaseItemKind.audio || title.type == BaseItemKind.audioBook;
}
