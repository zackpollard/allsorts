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

/// What comes of all videos of an offer together, and the file that says the most about it.
typedef OfferForecast = ({QualityForecast forecast, MediaSourceInfo file});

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

  /// What the server has said, by the qualities of videos and of music that it was asked with.
  final _answers = <(Quality, Quality), Future<List<DownloadOffer>>>{};

  /// Those of them that have come.
  final _said = <(Quality, Quality), List<DownloadOffer>>{};
  Set<String>? _switchedOff;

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

  /// Whether what the server has said last is about what is chosen now.
  bool get _isAnswered => !isAsking && error == null;

  /// Of what there is a quality to choose. The others come as they are.
  List<OfferPart> get parts => [
    for (final part in OfferPart.values)
      if (items.any((item) => OfferPart.of(item) == part && _canShrink(item))) part,
  ];

  /// What the server can convert videos to for this device, the simplest first.
  List<String> get codecs => _here.listCodecs();

  /// Asks the server what comes of what is chosen. What it has said once, it is not asked again.
  Future<void> ask() async {
    final asked = _asked = _find(videos: qualityOf(OfferPart.videos));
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
      _logger.error('Nothing known of a download', error, stack);
      if (identical(asked, _asked)) {
        this.error = error;
        _asked = null;
      }
    }
    revision.value++;
  }

  /// What the server says is kept. What it did not say is asked for again the next time.
  Future<List<DownloadOffer>> _find({required Quality videos}) {
    final key = _keyOf(videos);
    return _answers[key] ??= _look({OfferPart.videos: key.$1, OfferPart.music: key.$2}).then(
      (offers) => _said[key] = offers,
      onError: (Object error, StackTrace stack) {
        _answers.remove(key);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  (Quality, Quality) _keyOf(Quality videos) => (videos, qualityOf(OfferPart.music));

  Future<List<DownloadOffer>> _look(Map<OfferPart, Quality> qualities) async {
    Quality find(BaseItemDto item) => qualities[OfferPart.of(item)] ?? Quality.best;
    return _offers.isEmpty
        ? await _here.lookAll(items, findQuality: find)
        : [
            for (final some in portionsOf([..._offers.indexed], copiesAskedAtOnce))
              ...await Future.wait([for (final (index, offer) in some) _lookAgain(offer, find(items[index]))]),
          ];
  }

  Future<DownloadOffer> _lookAgain(DownloadOffer offer, Quality quality) async =>
      offer.quality == quality ? offer : await _here.lookAgain(offer, quality: quality);

  Quality _findQuality(BaseItemDto item) => _qualities[OfferPart.of(item)] ?? Quality.best;

  /// Asks about the qualities of a title by itself that nobody has chosen yet as well, one after the other, for as long as
  /// that [isWanted]. Whoever chooses one then need not wait. What the server does not say stays a guess.
  Future<void> askAhead({required bool Function() isWanted}) async {
    if (files.isEmpty || !parts.contains(OfferPart.videos)) {
      return;
    }

    for (final quality in listQualitiesOf(OfferPart.videos)) {
      if (_said.containsKey(_keyOf(quality))) {
        continue;
      }

      try {
        await _find(videos: quality);
      } on Exception catch (error) {
        return _logger.debug('No more is known of other qualities: $error');
      }
      if (!isWanted()) {
        return;
      }

      revision.value++;
    }
  }

  /// Whether there are few enough videos to [foretell] what comes of them.
  bool get canForetell => _of(OfferPart.videos).fold(0, (sum, it) => sum + it.$2.titles.length) <= mostForetold;

  /// What would come of the videos in a [quality] that somebody only thinks about. Null where there are none. Throws as
  /// [PersonDownloads.lookAgain] does.
  Future<OfferForecast?> foretell(Quality quality) async => _foresee(await _find(videos: quality));

  /// The same as far as the server has said it already.
  QualityForecast? forecastIn(Quality quality) => switch (_said[_keyOf(quality)]) {
    final List<DownloadOffer> offers => _foresee(offers)?.forecast,
    null => null,
  };

  OfferForecast? _foresee(List<DownloadOffer> offers) {
    final files = [
      for (final (index, offer) in offers.indexed)
        if (OfferPart.of(items[index]) == OfferPart.videos)
          for (final title in offer.titles)
            ?_findOwn(title.files) ?? chooseFile(title.files) ?? title.files.firstOrNull,
    ];
    final known = [
      for (final file in files)
        if (file.forecast case final QualityForecast forecast) (forecast: forecast, file: file.source),
    ];
    return switch (known) {
      [] => null,
      [final only] => only,
      _ => _sumUpForecasts(known),
    };
  }

  /// One converted video makes it a conversion, and what is not the same of all of them is not said.
  static OfferForecast _sumUpForecasts(List<OfferForecast> known) {
    final facts = [for (final (:forecast, file: _) in known) ?forecast.facts];
    final isCodecSame = {for (final it in facts) it.codec}.length == 1;
    final isSizeSame = {for (final it in facts) it.lines}.length == 1;
    final sizes = [for (final (:forecast, :file) in known) forecast.size ?? file.size];
    final telling = known.where((it) => it.forecast.gaps.isNotEmpty).firstOrNull ?? known.first;
    return (
      forecast: QualityForecast(
        delivery: known
            .map((it) => it.forecast.delivery)
            .reduce((most, other) => other.index > most.index ? other : most),
        facts: StreamFacts(
          codec: isCodecSame ? facts.first.codec : null,
          width: isSizeSame ? facts.first.width : null,
          height: isSizeSame ? facts.first.height : null,
        ),
        size: sizes.contains(null) ? null : sizes.nonNulls.fold<int>(0, (sum, size) => sum + size),
        gaps: {for (final (:forecast, file: _) in known) ...forecast.gaps},
      ),
      file: telling.file,
    );
  }

  /// See [PersonDownloads.findSwitchedOff]. Empty where there are no videos.
  Future<Set<String>> findSwitchedOff() async {
    final video = [
      for (final (_, offer) in _of(OfferPart.videos))
        for (final title in offer.titles) title.item,
    ].firstOrNull;
    return video == null ? const {} : _switchedOff ??= await _here.findSwitchedOff(video);
  }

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
  TitleFile? get _own => _findOwn(files);

  TitleFile? _findOwn(List<TitleFile> files) => files.where((file) => file.source.id == _version).firstOrNull;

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
      _isAnswered &&
      _offers.every(
        (offer) =>
            offer.titles.isNotEmpty &&
            offer.titles.every((title) => title.isHere) &&
            _here.wishes.any((wish) => wish.key == offer.key && wish.quality == offer.quality),
      );

  /// How many bytes are to come. As long as the server has not said it, that is a guess.
  int get size => sizeOf(null);

  /// Whether nobody can say for sure.
  bool get isGuess => isGuessOf(null);

  /// The [size] of one part of it, or of all.
  int sizeOf(OfferPart? part) {
    final some = _of(part);
    return _isAnswered ? _own?.size ?? some.fold(0, (sum, it) => sum + it.$2.size) : _sumUp(some, _findQuality);
  }

  /// See [isGuess].
  bool isGuessOf(OfferPart? part) {
    if (!_isAnswered) {
      return (part == null ? parts : [part]).any((part) => qualityOf(part) != Quality.best);
    }
    return _own == null ? _of(part).any((it) => it.$2.copyCount > 0) : _own!.copy != null;
  }

  /// About how many bytes there are of the [part] in a [quality].
  int sizeIn(OfferPart part, Quality quality) =>
      (part == OfferPart.videos ? forecastIn(quality)?.size : null) ?? _sumUp(_of(part), (_) => quality);

  int _sumUp(Iterable<(BaseItemDto, DownloadOffer)> some, Quality Function(BaseItemDto item) findQuality) => [
    for (final (item, offer) in some) offer.sizeUpTo(fitQuality(item, findQuality(item)).most, file: _own?.source),
  ].fold(0, (sum, size) => sum + size);

  Iterable<(BaseItemDto, DownloadOffer)> _of(OfferPart? part) => [
    for (final (index, offer) in _offers.indexed)
      if (part == null || OfferPart.of(items[index]) == part) (items[index], offer),
  ];

  /// How many bits a second the largest file of the [part] has. Null when nobody knows that of each of them.
  int? bitrateOf(OfferPart part) {
    final rates = [
      for (final (_, offer) in _of(part))
        for (final title in offer.titles) (_own ?? chooseFile(title.files))?.source.bitrate,
    ];
    return rates.isEmpty || rates.contains(null)
        ? null
        : rates.nonNulls.reduce((most, rate) => rate > most ? rate : most);
  }

  /// What there is to choose from without putting one together, best first: the files as they are, and what is less than
  /// that.
  List<Quality> listQualitiesOf(OfferPart part) {
    final inForce = markedIn(part);
    return [
      Quality.best,
      for (final step in listQualities(
        chosen: inForce.custom == null ? inForce.most : null,
        fileBitrate: bitrateOf(part),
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
    if (_isAnswered)
      for (final (_, offer) in _of(part))
        for (final title in offer.titles) ?(_own ?? chooseFile(title.files))?.forecast?.facts,
  };

  /// Where something else comes than somebody chose, each once.
  List<OfferGap> get gaps {
    final gaps = <QualityGap, OfferGap>{};
    for (final offer in _isAnswered ? _offers : const <DownloadOffer>[]) {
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
