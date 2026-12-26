import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../constants.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../playback/connection.dart';
import '../playback/quality.dart';
import '../playback/quality_forecast.dart';
import '../playback/stream_facts.dart';
import '../portions.dart';
import '../ports.dart';
import 'download_wish.dart';
import 'person_downloads.dart';
import 'title_files.dart';

/// Videos and music have qualities of their own.
enum OfferPart {
  videos,
  music;

  /// Null for a book, which only comes as it is.
  static OfferPart? of(BaseItemDto item) => switch (item) {
    _ when item.isBook => null,
    _ => item.isMusic ? music : videos,
  };
}

/// Where something else comes than somebody chose, and the file that shows it.
typedef OfferGap = ({QualityGap gap, TitleFile file});

/// What somebody wants on this device and has not said yes to yet: in which quality, which version, and with what sound.
class OfferDraft {
  OfferDraft({
    required PersonDownloads here,
    required this.items,
    required bool Function(BaseItemDto item) canShrink,
    required Logger logger,
    Quality videos = Quality.best,
    Quality music = Quality.best,
  }) : _here = here,
       _canShrink = canShrink,
       _logger = logger,
       _qualities = {OfferPart.videos: videos, OfferPart.music: music};

  /// Each of them is taken by itself.
  final List<BaseItemDto> items;
  final PersonDownloads _here;
  final bool Function(BaseItemDto item) _canShrink;
  final Logger _logger;
  final Map<OfferPart, Quality> _qualities;

  /// What the server has said, by the qualities that it was asked with.
  final _answers = <(Quality, Quality), Future<List<DownloadOffer>>>{};

  /// What it is asked now.
  Future<List<DownloadOffer>>? _asked;
  var _offers = const <DownloadOffer>[];
  String? _version;
  int? _audioIndex;

  /// Changes with everything here.
  final revision = Observable(0);

  /// All of them as one, as the server has last said it. Null until it has.
  DownloadOffer? offer;

  /// Why it says nothing.
  Exception? error;

  bool get isAsking => _asked != null;

  /// Of what there is a quality to choose. The others come as they are.
  List<OfferPart> get parts => [
    for (final part in OfferPart.values)
      if (items.any((item) => OfferPart.of(item) == part && _canShrink(item))) part,
  ];

  /// Asks the server what comes of what is chosen. What it has said once, it is not asked again.
  Future<void> ask() async {
    final key = (_qualities[OfferPart.videos]!, _qualities[OfferPart.music]!);
    final asked = _asked = _answers[key] ??= _look();
    error = null;
    revision.value++;
    try {
      final offers = await asked;
      if (identical(asked, _asked)) {
        _offers = offers;
        offer = DownloadOffer.sumUp(offers);
        _asked = null;
      }
    } on Exception catch (error, stack) {
      _answers.removeWhere((_, other) => identical(asked, other));
      _logger.error('Nothing known of a download', error, stack);
      if (identical(asked, _asked)) {
        this.error = error;
        _asked = null;
      }
    }
    revision.value++;
  }

  Future<List<DownloadOffer>> _look() async => _offers.isEmpty
      ? await _here.lookAll(items, findQuality: _findQuality)
      : [
          for (final some in portionsOf([..._offers.indexed], copiesAskedAtOnce))
            ...await Future.wait([for (final (index, offer) in some) _lookAgain(offer, items[index])]),
        ];

  Future<DownloadOffer> _lookAgain(DownloadOffer offer, BaseItemDto item) async {
    final quality = _findQuality(item);
    return offer.quality == quality ? offer : await _here.lookAgain(offer, quality: quality);
  }

  Quality _findQuality(BaseItemDto item) => _qualities[OfferPart.of(item)] ?? Quality.best;

  Quality qualityOf(OfferPart part) => _qualities[part]!;

  Future<void> chooseQuality(OfferPart part, Quality quality) {
    _qualities[part] = quality;
    return ask();
  }

  /// The files of a title by itself, where somebody may choose one.
  List<TitleFile> get files => switch (_offers) {
    [DownloadOffer(titles: [final only])] => only.files,
    _ => const [],
  };

  void chooseVersion(TitleFile file) {
    _version = file.source.id;
    _audioIndex = null;
    revision.value++;
  }

  /// The version that somebody chose.
  TitleFile? get _own => files.where((file) => file.source.id == _version).firstOrNull;

  /// What comes of a title by itself.
  TitleFile? get file => _own ?? chooseFile(files) ?? files.where((file) => file.sounds.isNotEmpty).firstOrNull;

  void chooseSound(int index) {
    _audioIndex = index;
    revision.value++;
  }

  /// The track that somebody wants a copy to have. Null for the one it has anyway, and for what comes with them all.
  int? get audioIndex => file?.sounds.contains(_audioIndex) ?? false ? _audioIndex : null;

  /// Whether there is anything to fetch as things stand.
  bool get canCome {
    final offer = this.offer;
    return offer != null &&
        error == null &&
        offer.isAllowed &&
        !isHereAlready &&
        (offer.titles.length > 1
            ? offer.unplayableCount < offer.titles.length
            : (file?.canCome ?? false) || audioIndex != null || offer.kind == DownloadKind.next);
  }

  /// Whether that is just what somebody has here, or on its way.
  bool get isHereAlready =>
      _version == null &&
      audioIndex == null &&
      _offers.isNotEmpty &&
      !isAsking &&
      _offers.every(
        (offer) =>
            offer.titles.isNotEmpty &&
            offer.titles.every((title) => title.isHere) &&
            _here.wishes.any((wish) => wish.key == offer.key && wish.quality == offer.quality),
      );

  /// How many bytes are to come. As long as the server is asked, that is how many it can be at the most.
  int get size => sizeOf(null);

  /// Whether nobody can say for sure.
  bool get isGuess => isGuessOf(null);

  /// The [size] of one part of it, or of all.
  int sizeOf(OfferPart? part) {
    final some = _of(part);
    return isAsking ? _sumUp(some, _findQuality) : _own?.size ?? some.fold(0, (sum, it) => sum + it.$2.size);
  }

  /// See [isGuess].
  bool isGuessOf(OfferPart? part) {
    if (isAsking) {
      return (part == null ? parts : [part]).any((part) => qualityOf(part) != Quality.best);
    }
    return _own == null ? _of(part).any((it) => it.$2.copyCount > 0) : _own!.copy != null;
  }

  /// How many bytes there are of the [part] in a [quality], at the most.
  int sizeIn(OfferPart part, Quality quality) => _sumUp(_of(part), (_) => quality);

  int _sumUp(Iterable<(BaseItemDto, DownloadOffer)> some, Quality Function(BaseItemDto item) findQuality) => [
    for (final (item, offer) in some) offer.sizeUpTo(fitQuality(item, findQuality(item)).most, file: _own?.source),
  ].fold(0, (sum, size) => sum + size);

  Iterable<(BaseItemDto, DownloadOffer)> _of(OfferPart? part) => [
    for (final (index, offer) in _offers.indexed)
      if (part == null || OfferPart.of(items[index]) == part) (items[index], offer),
  ];

  /// What there is to choose from, best first: the files as they are, and what is less than that.
  List<Quality> listQualitiesOf(OfferPart part) {
    final rates = [
      for (final (_, offer) in _of(part))
        for (final title in offer.titles) (_own ?? chooseFile(title.files))?.source.bitrate,
    ];
    final largest = rates.isEmpty || rates.contains(null)
        ? null
        : rates.nonNulls.reduce((most, rate) => rate > most ? rate : most);
    final inForce = markedIn(part);
    return [
      Quality.best,
      for (final step in listQualities(
        chosen: inForce.custom == null ? inForce.most : null,
        fileBitrate: largest,
        steps: part == OfferPart.music ? musicQualitySteps : qualitySteps,
      ))
        Quality.upTo(step),
    ];
  }

  /// The one of them that is in force. A file that is less than what was chosen comes as it is.
  Quality markedIn(OfferPart part) {
    final chosen = qualityOf(part);
    final source = offer?.kind == DownloadKind.title ? file?.source : null;
    return chosen.custom == null && source != null && chosen.isMetBy(source) ? Quality.best : chosen;
  }

  /// What the server makes of the [part], or what its files are, each once. Empty while it is asked.
  Set<StreamFacts> listFacts(OfferPart part) => {
    if (!isAsking)
      for (final (_, offer) in _of(part))
        for (final title in offer.titles) ?(_own ?? chooseFile(title.files))?.forecast?.facts,
  };

  /// Where something else comes than somebody chose, each once.
  List<OfferGap> get gaps {
    final gaps = <QualityGap, OfferGap>{};
    for (final offer in isAsking ? const <DownloadOffer>[] : _offers) {
      for (final title in offer.titles) {
        final file = _own ?? chooseFile(title.files);
        for (final gap in file?.gaps ?? const <QualityGap>{}) {
          gaps[gap] ??= (gap: gap, file: file!);
        }
      }
    }
    return [
      for (final gap in gaps.values)
        if (_isWorthAWord(gap)) gap,
    ];
  }

  /// Whoever only says how many bits there may be has said nothing of lines.
  bool _isWorthAWord(OfferGap gap) => switch (gap.gap) {
    QualityGap.fewerLines => gap.file.quality.custom != null,
    // It is as good as it gets, which is only worth telling where somebody looks at that one file.
    QualityGap.fileIsSmaller || QualityGap.fileHasFewerBits => gap.file.quality.custom != null && files.isNotEmpty,
    _ => true,
  };

  static const _harmless = {QualityGap.fileIsSmaller, QualityGap.fileHasFewerBits};

  /// Whether there is something to choose or to know before any of it comes.
  bool get isWorthAsking {
    final offer = this.offer!;
    return !offer.isAllowed ||
        offer.unplayableCount > 0 ||
        offer.size > offer.room ||
        files.where((file) => file.canCome).length > 1 ||
        (chooseFile(files)?.sounds.length ?? 0) > 1 ||
        offer.titles.any((title) => losesPicture(chooseFile(title.files))) ||
        gaps.any((gap) => !_harmless.contains(gap.gap)) ||
        hasNext;
  }

  /// Whether something is meant that nobody has said: of a series that was chosen among others, the next episodes.
  bool get hasNext => _offers.length > 1 && _offers.any((offer) => offer.kind == DownloadKind.next);

  /// Whether the server converts the picture only because this device does not play it.
  static bool losesPicture(TitleFile? file) =>
      file?.copy != null && !file!.copy!.isPictureKept && file.quality == Quality.best;

  /// Has all of it brought here. See [PersonDownloads.add].
  Future<void> add({bool? mayCost}) async {
    for (final offer in _offers) {
      await _here.add(offer, file: _own?.source, audioIndex: audioIndex, mayCost: mayCost);
    }
  }
}
