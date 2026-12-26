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
import '../playback/custom_quality.dart';
import '../playback/device_profile.dart';
import '../playback/quality.dart';
import '../playback/size_guess.dart';
import '../playback/quality_forecast.dart';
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
    this.quality = Quality.best,
  });

  /// Several, to be shown as one before each is added by itself. A title that is in two of them counts once.
  /// All are meant to be in the same quality.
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
      quality: offers.first.quality,
    ),
  };

  final DownloadKind kind;
  final List<OfferedTitle> titles;

  /// How many bytes may still be put on this device.
  final int room;
  final BaseItemDto? holder;
  final List<BaseItemDto> parents;

  /// What somebody chose. What comes of it is a matter of each file, see [TitleFile.forecast].
  final Quality quality;

  /// See [DownloadWish.key]. Null when there is nothing.
  String? get key => switch (holder ?? titles.firstOrNull?.item) {
    final BaseItemDto item => DownloadWish.keyOf(kind, item),
    null => null,
  };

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

  /// Where what comes is not what somebody chose, for any of the titles that can come.
  Set<QualityGap> get gaps => {for (final title in titles) ...?chooseFile(title.files)?.gaps};

  /// How many titles come as a copy that the server makes for this device. Then [size] is only a guess.
  int get copyCount => titles.where((title) => chooseFile(title.files)?.copy != null).length;

  /// How many bytes are still to come, with the files that are taken unless someone chooses others.
  int get size => [
    for (final title in titles)
      if (!title.isHere) chooseFile(title.files)?.size ?? 0,
  ].fold(0, (sum, size) => sum + size);

  /// About so many bytes would come with [most] bits a second, for someone who has not asked the server for that yet. Null
  /// is for the files as they are. [file] is the version that somebody chose.
  int sizeUpTo(int? most, {MediaSourceInfo? file}) => [
    for (final OfferedTitle(:item, :files) in titles)
      if (file ?? chooseFile(files)?.source case final MediaSourceInfo source)
        _sizeUpTo(most, source, length: (source.runTimeTicks ?? item.runTimeTicks ?? 0).ticks),
  ].fold(0, (sum, size) => sum + size);

  static int _sizeUpTo(int? most, MediaSourceInfo file, {required Duration length}) {
    final size = file.size ?? 0;
    return most == null || length == Duration.zero
        ? size
        : min(
            size,
            guessSize(
              file,
              length: length,
              isPictureKept: false,
              pictureRate: most,
              soundRate: file.videoStream == null ? most : null,
            ),
          );
  }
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
    required FileReader files,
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
       _files = files,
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
  final FileReader _files;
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
  Future<bool>? _telling;
  Future<bool>? _comparing;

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
      for (final title in [...wish.replaced, ...wish.titles]) _nameOf(title): reportOf(title).received,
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
      for (final title in [...wish.replaced, ...wish.titles]) {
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

  /// What plays of [wish], in its order. A title that is not here as it is wanted now does so as it was before.
  List<BaseItemDto> listHere(DownloadWish wish) {
    final replaced = {for (final title in wish.replaced) title.id: title};
    return [for (final title in wish.titles) ?(findHere(title) ?? findHere(replaced[title.id] ?? title))];
  }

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

  /// The quality in which [item] is here or on its way, by itself or with what it was chosen with. Null when it is neither.
  Quality? qualityOf(BaseItemDto item) =>
      wishes.where((wish) => wish.item.id == item.id).firstOrNull?.quality ??
      switch (_known.titles[item.id]?.mediaSources.first) {
        final MediaSourceInfo file => TitleCopy.qualityOf(file),
        null => null,
      };

  /// How long the rest of [wish] takes, or null while nobody can tell.
  Duration? getTimeLeft(DownloadWish wish) {
    final (:received, :total, here: _, count: _, phase: _, problem: _) = sumUp(wish);
    return _downloads.getTimeLeft(wish.titles.map(_nameOf), missing: total - received);
  }

  /// Asks the server what there is to take, and what it would make of that in this [quality]. Throws [ApiException] and
  /// [PlaceGone].
  Future<DownloadOffer> look(BaseItemDto item, DownloadKind kind, {Quality quality = Quality.best}) async {
    final finder = _newFinder();
    final titles = await finder.getTitles(item, kind);
    final holder = kind == DownloadKind.title ? null : (await finder.getFacts([item.id!])).firstOrNull ?? item;
    return DownloadOffer(
      kind: kind,
      titles: await _offer(titles, isEachFile: kind == DownloadKind.title, quality: quality),
      room: await _downloads.getRoom(),
      holder: holder,
      parents: await finder.getParents(titles, holder: holder),
      quality: quality,
    );
  }

  /// The same [offer] in another [quality]. Nobody has to say again what there is for that. Throws [ApiException] and
  /// [PlaceGone].
  Future<DownloadOffer> lookAgain(DownloadOffer offer, {required Quality quality}) async => DownloadOffer(
    kind: offer.kind,
    titles: await _offer(
      [for (final title in offer.titles) title.item],
      isEachFile: offer.kind == DownloadKind.title,
      quality: quality,
    ),
    room: await _downloads.getRoom(),
    holder: offer.holder,
    parents: offer.parents,
    quality: quality,
  );

  /// Which codecs there are to choose from for what the server makes for this device, the simplest first.
  List<String> listCodecs() => mapCopyCapabilities(_findCapabilities())?.listCodecs() ?? const [];

  /// Which of them the owner of the server has switched off. The switches hold for all that it converts, so any [video] will
  /// do to find out. Throws as [lookAgain] does.
  Future<Set<String>> findSwitchedOff(BaseItemDto video) async {
    final asked = [...listCodecs().skip(1)];
    final answers = await Future.wait([
      for (final codec in asked)
        // With so little, no file is enough as it is.
        _offer(
          [video],
          isEachFile: false,
          quality: Quality.custom(CustomQuality(codec: codec, most: leastBitrate)),
        ),
    ]);
    return {
      for (final (index, titles) in answers.indexed)
        if (titles.single.files.any((file) => file.gaps.contains(QualityGap.codecSwitchedOff))) asked[index],
    };
  }

  /// What [look] says of several things that somebody chose at once, each in the quality that [findQuality] has for it.
  Future<List<DownloadOffer>> lookAll(
    List<BaseItemDto> items, {
    Quality Function(BaseItemDto item) findQuality = _takeBest,
  }) async => [
    for (final some in portionsOf(items, copiesAskedAtOnce))
      ...await Future.wait([for (final item in some) look(item, DownloadKind.of(item), quality: findQuality(item))]),
  ];

  static Quality _takeBest(BaseItemDto item) => Quality.best;

  /// Asks the server for copies of what does not play here, or is more than [quality]. [isEachFile] is for when someone may
  /// choose among several of one title. Otherwise the one that comes as it is is enough. [audioIndex] is for one whose sound
  /// is known already.
  Future<List<OfferedTitle>> _offer(
    List<BaseItemDto> titles, {
    required Quality quality,
    bool isEachFile = false,
    int? audioIndex,
  }) async {
    final (capabilities, choices) = (_findCapabilities(), _findChoices());
    int? findSound(BaseItemDto title, MediaSourceInfo file) => audioIndex ?? _findSound(title, file);
    final listed = {
      for (final title in titles)
        title: listFiles(
          title,
          capabilities,
          choices: choices,
          findSound: (file) => findSound(title, file),
          quality: fitQuality(title, quality),
        ),
    };
    final asked = [
      for (final MapEntry(key: title, value: files) in listed.entries)
        if (isEachFile || !files.any((file) => file.isEnough))
          for (final file in files)
            if (!file.isEnough) (title: title, file: file),
    ];
    final maker = asked.isEmpty ? null : await _newMaker();
    final answered = <TitleFile, TitleFile>{};
    while (answered.length < asked.length) {
      await Future.wait([
        for (final (:title, :file) in asked.skip(answered.length).take(copiesAskedAtOnce))
          maker!
              .ask(title, file.source, audioIndex: findSound(title, file.source), quality: file.quality)
              .then(
                (answer) => answered[file] = file.withAnswer(
                  answer,
                  isPlayed: canPlayFile(file.source, capabilities, choices: choices),
                ),
              ),
      ]);
    }
    return [
      for (final MapEntry(key: title, value: files) in listed.entries)
        _describe(title, [for (final file in files) answered[file] ?? file]),
    ];
  }

  OfferedTitle _describe(BaseItemDto item, List<TitleFile> files) =>
      (item: item, files: files, isHere: _findSame(item, files) != null);

  Future<CopyMaker> _newMaker() async {
    final client = _clientNow;
    return CopyMaker(
      client: client,
      files: _files,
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
        quality: offer.quality,
      ),
      outdated: _listOutdated(titles),
    );
  }

  /// Has what is in [offers] brought here in the place of these [copies], wherever this person wanted those. All else that
  /// was chosen with them stays as it is. [file] is for one title by itself, and otherwise each keeps its version. The rest
  /// is as for [add].
  Future<void> replace(
    List<BaseItemDto> copies,
    List<DownloadOffer> offers, {
    MediaSourceInfo? file,
    int? audioIndex,
    bool? mayCost,
  }) async {
    final offered = {
      for (final offer in offers)
        for (final title in offer.titles) title.item.id: title,
    };
    final others = <String, BaseItemDto>{};
    for (final copy in copies) {
      final wanted = file ?? copy.mediaSources.first;
      final chosen = await _choose([?offered[copy.id]], wanted: wanted, audioIndex: audioIndex);
      if (chosen.firstOrNull case final BaseItemDto other) {
        others[_nameOf(copy)] = other;
      }
    }
    final outdated = _listOutdated(others.values);
    for (final wish in wishes) {
      await _downloads.change(
        _account.id,
        wish.key,
        (wish) => _replaceIn(wish, others, mayCost: mayCost),
        outdated: outdated,
      );
    }
  }

  /// [wish] with [others] in the place of its titles, by the names of the files that these had.
  DownloadWish _replaceIn(DownloadWish wish, Map<String, BaseItemDto> others, {required bool? mayCost}) {
    final copies = [...wish.titles.where((title) => others.containsKey(_nameOf(title)))];
    if (copies.isEmpty) {
      return wish;
    }

    final titles = [for (final title in wish.titles) others[_nameOf(title)] ?? title];
    final qualities = {for (final title in titles) TitleCopy.qualityOf(title.mediaSources.first)};
    return wish.copyWith(
      titles: titles,
      // They play until the others are here.
      replaced: [...wish.replaced, ...copies.where(_isHere)],
      mayCost: mayCost,
      isPaused: false,
      // What comes next still has the one that somebody chose for that.
      quality: wish.kind == DownloadKind.next || qualities.length > 1 ? null : qualities.single,
    );
  }

  Set<String> _listOutdated(Iterable<BaseItemDto> titles) => {
    for (final title in titles)
      if (_isReplacing(title)) _nameOf(title),
  };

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
  /// someone chose another version, other sound or another quality than that has.
  BaseItemDto? _findSame(BaseItemDto item, List<TitleFile> files, {MediaSourceInfo? wanted, int? audioIndex}) {
    bool isSame(BaseItemDto title) {
      final own = title.mediaSources.first;
      final file = files.where((file) => file.source.id == own.id && file.source.size == own.size).firstOrNull;
      if (file == null || file.source.id != (wanted?.id ?? own.id)) {
        return false;
      }

      return switch (TitleCopy.of(own)) {
        final TitleCopy copy =>
          copy.quality == file.quality &&
              (audioIndex == null || copy.recount(file.source, before: own).audioIndex == audioIndex),
        // The server may be of no help with a smaller one.
        null => file.quality.isMetBy(own) || file.refusal != null,
      };
    }

    return _known.here[item.id]?.reversed.where(isSame).firstOrNull;
  }

  Future<BaseItemDto> _keep(BaseItemDto item, MediaSourceInfo source) async =>
      keepFile(item, source, version: await _findVersion(item, source));

  /// Another copy is made for the sound of another track.
  Future<TitleCopy?> _findCopyWith(BaseItemDto item, TitleFile file, {required int? audioIndex}) async {
    final TitleFile(:source, :copy, :canPlay, :quality) = file;
    final isOther = (!canPlay || copy != null) && audioIndex != null && audioIndex != copy?.audioIndex;
    if (!isOther) {
      return copy;
    }

    final answer = await (await _newMaker()).ask(item, source, audioIndex: audioIndex, quality: quality);
    return answer.copy ?? copy;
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
  Future<void> refresh() async {
    if (await tell()) {
      await compare();
    }
  }

  /// Tells the server what it has missed, also about titles that were taken away since. Returns false when it did not
  /// listen.
  Future<bool> tell() => _telling ??= _ask(_tell).whenComplete(() => _telling = null);

  /// Asks what has changed there, and finds the next episodes.
  Future<void> compare() => _comparing ??= _ask(() async {
    if (wishes.isNotEmpty) {
      await _renew();
      await _findNext();
    }
  }).whenComplete(() => _comparing = null);

  /// Returns whether the server was there for [work].
  Future<bool> _ask(Future<void> Function() work) async {
    if (_newClient()?.token == null) {
      return false;
    }

    try {
      await work();
      return true;
    } on ServerUnreachable catch (error) {
      _logger.debug('What is here was not compared: $error');
    } on Exception catch (error, stack) {
      _logger.error('Could not compare what is here', error, stack);
    }
    return false;
  }

  /// A device that has woken the app may end it at any moment, so what was told by then is written down on the way.
  Future<void> _tell() async {
    final untold = _notes.untold;
    final told = <String, UserItemDataDto?>{};
    var writtenAt = _now();
    await for (final MapEntry(key: id, value: marks) in NoteTeller(
      client: _newClient()!,
      logger: _logger,
      now: _now,
    ).tell(untold)) {
      // One that is gone there but still here keeps its note. Nothing else knows it, and the title may come back.
      if (marks != null || !hasTitle(id)) {
        told[id] = marks;
      }
      final now = _now();
      if (now.difference(writtenAt).abs() >= toldInterval) {
        await _forgetTold(told, untold);
        told.clear();
        writtenAt = now;
      }
    }
    await _forgetTold(told, untold);
  }

  Future<void> _forgetTold(Map<String, UserItemDataDto?> told, Map<String, WatchNote> untold) async {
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
      await _downloads.change(_account.id, wish.key, (wish) => wish.map(change), outdated: outdated);
    }
  }

  /// Takes over the numbers that the tracks of [item] have on the server by now, for a file that is here. It counts anew
  /// when subtitles are put beside a video, and everything here is known by these numbers.
  Future<void> recount(BaseItemDto item) async {
    final counted = [
      for (final wish in wishes)
        ...[
          ...wish.replaced,
          ...wish.titles,
        ].where((title) => title.id == item.id && !identical(_recount(title, item), title)),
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
    return withFile(title, counted);
  }

  static String _listTracks(MediaSourceInfo file) => [
    for (final MediaStream(:index, :type, :codec, :language, :path) in file.mediaStreams)
      '$index $type $codec $language $path',
  ].join('\n');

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
    for (final wish in wishes) {
      final renewed = <String, BaseItemDto>{};
      for (final own in wish.titles.where((title) => found.containsKey(title.id) && !_isHere(title))) {
        renewed[_nameOf(own)] = await _chooseAgain(found[own.id]!, own, quality: wish.quality) ?? own;
      }
      await _downloads.change(
        _account.id,
        wish.key,
        (wish) => wish.map((title) {
          // What a title belongs to has no file.
          final item = found.containsKey(title.id) ? renewed[_nameOf(title)] : null;
          return item == null || _isHere(title) || isSameJson(item.json, title.json) ? title : item;
        }),
      );
    }
  }

  /// [own] with what the server has of [item] by now, or null when that is nothing for this device. A copy of the same file
  /// stays the same one, so that it goes on where it was. No other version takes the place of one that is still there:
  /// someone may have chosen it.
  Future<BaseItemDto?> _chooseAgain(BaseItemDto item, BaseItemDto own, {required Quality quality}) async {
    final before = own.mediaSources.first;
    final file = item.mediaSources.where((file) => file.id == before.id).firstOrNull;
    if (file == null) {
      return (await _choose(await _offer([item], quality: quality))).firstOrNull;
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
    // What comes as it is was wanted like that, whatever the others of the same wish are.
    final isAsItIs = copy == null && file.size == before.size;
    final offered = await _offer([only], quality: isAsItIs ? Quality.best : quality, audioIndex: audioIndex);
    final TitleFile(:canCome, copy: other) = offered.single.files.single;
    return canCome ? _keep(item, other?.describe(file) ?? file) : null;
  }

  Future<void> _findNext() async {
    for (final wish in wishes.where((wish) => wish.kind == DownloadKind.next)) {
      final finder = _newFinder();
      final next = await finder.getTitles(wish.holder!, DownloadKind.next, refused: wish.refused);
      final ids = {for (final title in next) title.id};
      final known = {for (final title in wish.titles) title.id};
      final unknown = [...next.where((title) => !known.contains(title.id))];
      final added = await _choose(await _offer(unknown, quality: wish.quality));
      // Those seen elsewhere before they were here need not come any more.
      bool isWanted(BaseItemDto title) => ids.contains(title.id) || _isHere(title);
      if (added.isEmpty && wish.titles.every(isWanted)) {
        continue;
      }

      final parents = await finder.getParents([...wish.titles.where(isWanted), ...added], holder: wish.holder);
      await _downloads.change(_account.id, wish.key, (current) {
        // Somebody has taken them anew meanwhile, maybe in another quality. What comes next was looked up for that.
        if (current.addedAt != wish.addedAt) {
          return current;
        }

        final titles = [
          for (final title in current.titles)
            // One that is here in another quality stays as it is.
            ?isWanted(title) ? title : current.replaced.where((old) => old.id == title.id).firstOrNull,
          ...added,
        ];
        return current.copyWith(titles: titles..sort(byNumber), parents: parents);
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
      if (listHere(wish).any(_isHeard)) wish.item,
  ];

  @override
  Future<List<BaseItemDto>> getSongs(String id) async => [
    for (final wish in wishes.where((wish) => wish.item.id == id).take(1)) ...listHere(wish).where(_isHeard),
  ];

  static bool _isHeard(BaseItemDto title) => title.type == BaseItemKind.audio || title.type == BaseItemKind.audioBook;
}
