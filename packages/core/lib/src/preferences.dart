import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'accounts/account.dart';
import 'accounts/following_settings.dart';
import 'constants.dart';
import 'display_zoom.dart';
import 'language/language.dart';
import 'library/home_rows.dart';
import 'library/home_suggestions.dart';
import 'library/item_filters.dart';
import 'live_tv/programme_query.dart';
import 'music/loudness.dart';
import 'music/music_facts.dart';
import 'observable.dart';
import 'playback/custom_quality.dart';
import 'playback/player.dart';
import 'playback/quality.dart';
import 'playback/still_watching.dart';
import 'playback/track_memory.dart';
import 'ports.dart';
import 'time_zones.dart';

/// One choice that survives a restart. Unreadable values fall back to the initial one.
class Setting<T> extends Observable<T> {
  Setting._(KeyValueStore store, String key, this.initial, T Function(String) read, String Function(T) write)
    : super(_read(store, key, initial, read)) {
    listen((value) => store.write(key, value == initial ? null : write(value)));
    if (store is FollowingSettings) {
      store.listen(key, () => value = _read(store, key, initial, read));
    }
  }

  static Setting<bool> flag(KeyValueStore store, String key, {required bool initial}) =>
      Setting._(store, key, initial, (stored) => stored == 'on', (value) => value ? 'on' : 'off');

  static Setting<String> text(KeyValueStore store, String key, {String initial = ''}) =>
      Setting._(store, key, initial, (stored) => stored, (value) => value);

  static Setting<String?> code(KeyValueStore store, String key) =>
      Setting._(store, key, null, (stored) => stored, (value) => value!);

  static Setting<int> number(KeyValueStore store, String key, {required int initial}) =>
      Setting._(store, key, initial, (stored) => int.tryParse(stored) ?? initial, (value) => '$value');

  static Setting<int?> limit(KeyValueStore store, String key) =>
      Setting._(store, key, null, int.tryParse, (value) => '$value');

  static Setting<Quality> quality(KeyValueStore store, String key, {required Quality initial}) =>
      Setting._(store, key, initial, (stored) => Quality.read(stored) ?? initial, (value) => value.write());

  /// The same, with null for somebody who wants to be asked every time.
  static Setting<Quality?> qualityOrAsk(KeyValueStore store, String key) =>
      Setting._(store, key, Quality.best, Quality.read, (value) => value?.write() ?? 'ask');

  /// The parts that somebody last put together.
  static Setting<CustomQuality?> custom(KeyValueStore store, String key) =>
      Setting._(store, key, null, CustomQuality.read, (value) => value!.write());

  static Setting<E> choice<E extends Enum>(KeyValueStore store, String key, List<E> values, {required E initial}) =>
      Setting._(store, key, initial, (stored) => values.asNameMap()[stored] ?? initial, (value) => value.name);

  /// The same, with null for as long as nobody has chosen.
  static Setting<E?> wish<E extends Enum>(KeyValueStore store, String key, List<E> values) =>
      Setting._(store, key, null, (stored) => values.asNameMap()[stored], (value) => value!.name);

  /// A level of [DisplayZoom].
  static Setting<int> zoom(KeyValueStore store, String key, {int initial = DisplayZoom.usual}) =>
      Setting._(store, key, initial, (stored) => DisplayZoom.read(stored) ?? initial, DisplayZoom.nameOf);

  /// Something with parts. [read] returns null for what it does not know.
  static Setting<T> json<T>(
    KeyValueStore store,
    String key, {
    required T initial,
    required T? Function(Object? json) read,
    required Object? Function(T value) write,
  }) =>
      Setting._(store, key, initial, (stored) => read(_decode(stored)) ?? initial, (value) => jsonEncode(write(value)));

  final T initial;

  static Object? _decode(String stored) {
    try {
      return jsonDecode(stored);
    } on FormatException {
      return null;
    }
  }

  static T _read<T>(KeyValueStore store, String key, T initial, T Function(String) read) {
    final stored = store.read(key);
    return stored == null ? initial : read(stored);
  }
}

enum ScreensaverKind { pictures, clock, black, off }

/// What to do on reaching an intro, credits and the like.
enum SegmentAction { none, ask, skip }

/// Which subtitles the server draws into the picture. The rest is drawn by the app.
enum DrawnInSubtitles { pictures, styled, all }

/// Choices that belong to this device, whoever is using it.
class DevicePreferences {
  DevicePreferences(KeyValueStore store, {DeviceUse use = DeviceUse.shared})
    : quality = Setting.quality(store, 'max_bitrate', initial: Quality.best),
      qualityAway = Setting.quality(store, 'max_bitrate_away', initial: Quality.automatic),
      qualityCostly = Setting.quality(store, 'max_bitrate_costly', initial: Quality.automatic),
      pictureShape = Setting.choice(store, 'picture_shape', PictureShape.values, initial: PictureShape.fit),
      isScreenFollowing = Setting.flag(store, 'screen_follows_film', initial: true),
      maxAudioChannels = Setting.limit(store, 'max_audio_channels'),
      areChannelsForAll = Setting.flag(store, 'max_audio_channels_for_all', initial: false),
      maxConvertedWidth = Setting.limit(store, 'max_converted_width'),
      isWidthForAll = Setting.flag(store, 'max_width_for_all', initial: false),
      convertedVideoCodec = Setting.text(store, 'converted_video_codec'),
      convertedAudioCodec = Setting.text(store, 'converted_audio_codec'),
      drawnInSubtitles = Setting.choice(
        store,
        'drawn_in_subtitles',
        DrawnInSubtitles.values,
        initial: DrawnInSubtitles.pictures,
      ),
      musicQuality = Setting.quality(store, 'max_music_bitrate', initial: Quality.best),
      musicQualityCostly = Setting.quality(store, 'max_music_bitrate_costly', initial: Quality.automatic),
      hasLevelPulls = Setting.flag(store, 'level_pulls', initial: true),
      isGoingSmall = Setting.flag(store, 'small_window', initial: true),
      usesCasts = Setting.flag(store, 'chromecasts', initial: true),
      downloadsMayCost = Setting.flag(store, 'downloads_may_cost', initial: false),
      removesWatched = Setting.flag(store, 'downloads_remove_watched', initial: false),
      downloadPlace = Setting.text(store, 'download_place'),
      zoom = Setting.zoom(store, 'zoom', initial: DisplayZoom.automatic),
      volume = Setting.number(store, 'volume', initial: PlaybackVolume.highest),
      isAskingWho = Setting.flag(store, 'ask_who', initial: use == DeviceUse.shared),
      timeZone = Setting.text(store, 'time_zone'),
      screensaver = Setting.choice(store, 'screensaver', ScreensaverKind.values, initial: ScreensaverKind.pictures),
      screensaverMinutes = Setting.number(store, 'screensaver_minutes', initial: 5),
      screensaverSeconds = Setting.number(store, 'screensaver_seconds', initial: 30),
      screensaverBrightness = Setting.number(store, 'screensaver_brightness', initial: 100),
      isScreensaverForAllAges = Setting.flag(store, 'screensaver_all_ages', initial: true);

  /// Of videos, at home.
  final Setting<Quality> quality;

  /// The same outside the server's own network.
  final Setting<Quality> qualityAway;

  /// The same where every byte costs something, see [NetworkKind.costly].
  final Setting<Quality> qualityCostly;

  /// Whether a finger that goes up or down on a video makes it brighter or louder.
  final Setting<bool> hasLevelPulls;

  /// Whether a video goes on in a small window when someone leaves the app for another one.
  final Setting<bool> isGoingSmall;

  /// Whether Chromecasts may be looked for and used from here.
  final Setting<bool> usesCasts;

  /// Whether what someone takes along may come where every byte costs something, unless they say otherwise for one.
  final Setting<bool> downloadsMayCost;

  /// Whether what was watched here goes by itself.
  final Setting<bool> removesWatched;

  /// The ID of the card that new ones go to. Empty for the device itself.
  final Setting<String> downloadPlace;

  /// For music, wherever this device is.
  final Setting<Quality> musicQuality;

  /// Where every byte costs something, no more than this of it.
  final Setting<Quality> musicQualityCostly;
  final Setting<PictureShape> pictureShape;

  /// Whether the screen shows as many pictures a second as the film has, where it can. See
  /// [PlaybackCapabilities.hasScreenRates].
  final Setting<bool> isScreenFollowing;

  /// Null for as many as the device can handle.
  final Setting<int?> maxAudioChannels;

  /// Whether [maxAudioChannels] also holds for sound that would not need converting.
  final Setting<bool> areChannelsForAll;

  /// Null leaves the size as it is.
  final Setting<int?> maxConvertedWidth;

  /// Whether [maxConvertedWidth] also holds for files that would not need converting.
  final Setting<bool> isWidthForAll;

  /// What the server converts to when it has the choice. Empty leaves it to the server.
  final Setting<String> convertedVideoCodec;
  final Setting<String> convertedAudioCodec;
  final Setting<DrawnInSubtitles> drawnInSubtitles;

  /// How large everything is drawn at a desk, where it depends on the screen.
  final Setting<int> zoom;

  /// How loud this app plays, see [QueuePlayer.setLevel].
  final Setting<int> volume;

  /// Whether several people are asked who is watching each time the app starts, and after a while out of sight.
  final Setting<bool> isAskingWho;

  /// One of [timeZones], for a device that does not know where it is. Empty for that of the device.
  final Setting<String> timeZone;
  final Setting<ScreensaverKind> screensaver;

  /// How long nobody has to touch the remote before it starts.
  final Setting<int> screensaverMinutes;

  /// How long each picture stays.
  final Setting<int> screensaverSeconds;

  /// In percent, for whoever leaves the TV on in a dark room.
  final Setting<int> screensaverBrightness;
  final Setting<bool> isScreensaverForAllAges;

  /// Null when it never starts by itself.
  Duration? get screensaverDelay =>
      screensaver.value == ScreensaverKind.off ? null : Duration(minutes: screensaverMinutes.value);
}

/// How subtitles are shown that bring a look of their own.
enum SubtitleLook {
  /// As the file has them.
  asMade,

  /// Like all others.
  own,
}

enum SubtitleColor {
  /// White, except where the file has colours to tell who speaks.
  original,
  white,
  grey,
  yellow,
  green,
  cyan,
}

/// What is behind the words.
enum SubtitleBackground { none, shaded, solid }

/// What sets the letters apart from the picture.
enum SubtitleEdge { shadow, outline, raised, depressed, none }

/// What everything is written in. The readable one sets letters apart that are easily taken for each other.
enum Typeface { ordinary, readable }

/// Choices that belong to one person. [FollowingSettings.followed] go with them to other devices.
class PersonPreferences {
  PersonPreferences(KeyValueStore store, String accountId)
    : _store = store,
      _accountId = accountId,
      isCinemaModeOn = Setting.flag(store, '$accountId/cinema_mode', initial: true),
      loudness = Setting.choice(store, '$accountId/loudness', Loudness.values, initial: Loudness.song),
      isShowingLyrics = Setting.flag(store, '$accountId/lyrics', initial: true),
      isInfoShown = Setting.flag(store, '$accountId/playback_info', initial: false),
      customQuality = Setting.custom(store, '$accountId/custom_quality'),
      downloadQuality = Setting.qualityOrAsk(store, '$accountId/download_quality'),
      musicDownloadQuality = Setting.qualityOrAsk(store, '$accountId/music_download_quality'),
      customDownloadQuality = Setting.custom(store, '$accountId/custom_download_quality'),
      zoom = Setting.zoom(store, '$accountId/display_size'),
      typeface = Setting.choice(store, '$accountId/typeface', Typeface.values, initial: Typeface.ordinary),
      hasClock = Setting.flag(store, '$accountId/clock_shown', initial: true),
      hasBackdrops = Setting.flag(store, '$accountId/backdrops', initial: true),
      hasThemeSongs = Setting.flag(store, '$accountId/theme_songs', initial: false),
      hasThemeVideos = Setting.flag(store, '$accountId/theme_videos', initial: false),
      reading = ReadingPreferences(store, accountId),
      isNextOffered = Setting.flag(store, '$accountId/offer_next', initial: true),
      stillWatching = Setting.choice(
        store,
        '$accountId/still_watching',
        StillWatchingLimit.values,
        initial: StillWatchingLimit.long,
      ),
      subtitleSize = Setting.number(store, '$accountId/subtitle_size', initial: 100),
      subtitleHeight = Setting.number(store, '$accountId/subtitle_height', initial: 0),
      isSubtitleBold = Setting.flag(store, '$accountId/subtitle_bold', initial: true),
      subtitleColor = Setting.choice(
        store,
        '$accountId/subtitle_color',
        SubtitleColor.values,
        initial: SubtitleColor.original,
      ),
      subtitleBackground = Setting.choice(
        store,
        '$accountId/subtitle_background',
        SubtitleBackground.values,
        initial: SubtitleBackground.none,
      ),
      subtitleEdge = Setting.choice(
        store,
        '$accountId/subtitle_edge',
        SubtitleEdge.values,
        initial: SubtitleEdge.shadow,
      ),
      subtitleLook = Setting.choice(
        store,
        '$accountId/subtitle_look',
        SubtitleLook.values,
        initial: SubtitleLook.asMade,
      ),
      otherAudioLanguages = [
        for (final number in _otherLanguages) Setting.code(store, '$accountId/audio_language_$number'),
      ],
      otherSubtitleLanguages = [
        for (final number in _otherLanguages) Setting.code(store, '$accountId/subtitle_language_$number'),
      ],
      resumeStepBack = Setting.number(store, '$accountId/resume_step_back', initial: 0),
      hdrBrightness = Setting.number(store, '$accountId/hdr_brightness', initial: 60),
      nextUpDays = Setting.number(store, '$accountId/next_up_days', initial: 365),
      isRewatching = Setting.flag(store, '$accountId/rewatching', initial: false),
      isNextUpMerged = Setting.flag(store, '$accountId/merged_next_up', initial: false),
      pinnedRows = Setting.json(
        store,
        '$accountId/pinned_rows',
        initial: const [],
        read: PinnedRow.readAll,
        write: (rows) => [for (final row in rows) row.toJson()],
      ),
      hasSuggestions = Setting.flag(store, '$accountId/home_suggestions', initial: false),
      thirdPlace = Setting.code(store, '$accountId/third_place'),
      channelFilter = Setting.choice(
        store,
        '$accountId/channel_filter',
        ChannelFilter.values,
        initial: ChannelFilter.all,
      ),
      suggestions = Setting.json(
        store,
        '$accountId/suggestions',
        initial: KeptSuggestions.none,
        read: KeptSuggestions.read,
        write: (kept) => kept.toJson(),
      ),
      searches = Setting.json(
        store,
        '$accountId/searches',
        initial: const [],
        read: (json) => json is List ? [...json.whereType<String>()] : null,
        write: (terms) => terms,
      ),
      _seriesTracks = Setting.json(
        store,
        '$accountId/series_tracks',
        initial: const {},
        read: (json) => json is Map<String, Object?>
            ? {
                for (final MapEntry(:key, :value) in json.entries)
                  if (value is Map<String, Object?>) key: SeriesTracks.fromJson(value),
              }
            : null,
        write: (all) => all.map((id, tracks) => MapEntry(id, tracks.toJson())),
      ),
      _segmentActions = {
        for (final type in segmentTypes)
          type: Setting.choice(
            store,
            '$accountId/segment_${type.value.toLowerCase()}',
            SegmentAction.values,
            initial: _askedFor.contains(type) ? SegmentAction.ask : SegmentAction.none,
          ),
      };

  /// The segments someone can have an opinion on.
  static const segmentTypes = [
    MediaSegmentType.intro,
    MediaSegmentType.outro,
    MediaSegmentType.recap,
    MediaSegmentType.preview,
    MediaSegmentType.commercial,
  ];
  static const _otherLanguages = [2, 3, 4];
  static const _askedFor = {MediaSegmentType.intro, MediaSegmentType.outro};

  final KeyValueStore _store;
  final String _accountId;
  final Setting<Loudness> loudness;

  /// Whether the server's own intros and trailers play before a film.
  final Setting<bool> isCinemaModeOn;

  /// Whether songs that have lyrics show them.
  final Setting<bool> isShowingLyrics;

  /// Whether the player shows how a video is played. It stays on for whoever looks into a trouble that comes and goes.
  final Setting<bool> isInfoShown;

  /// What this person last put together for watching. Null until they do. Whether it holds is up to the
  /// [DevicePreferences.quality] of where they are.
  final Setting<CustomQuality?> customQuality;

  /// In what quality this person takes videos along on this device. Null for somebody who wants to be asked every time.
  final Setting<Quality?> downloadQuality;

  /// The same for songs, for which nobody puts a quality together.
  final Setting<Quality?> musicDownloadQuality;

  /// What this person last put together for videos to take along. Null until they do.
  final Setting<CustomQuality?> customDownloadQuality;

  /// How large everything is drawn where the screen is across the room, for people who sit far away or see less well.
  final Setting<int> zoom;
  final Setting<Typeface> typeface;

  /// Whether the time stands above the libraries.
  final Setting<bool> hasClock;

  /// Whether a picture of the title stands behind the page.
  final Setting<bool> hasBackdrops;

  /// Whether the page of a title plays what belongs to it. Videos come before songs.
  final Setting<bool> hasThemeSongs;
  final Setting<bool> hasThemeVideos;
  final ReadingPreferences reading;

  /// Whether the next episode is offered while this one still runs.
  final Setting<bool> isNextOffered;
  final Setting<StillWatchingLimit> stillWatching;

  /// In percent of the normal size.
  final Setting<int> subtitleSize;

  /// How far up from their usual place, in percent of the screen.
  final Setting<int> subtitleHeight;
  final Setting<bool> isSubtitleBold;
  final Setting<SubtitleColor> subtitleColor;
  final Setting<SubtitleBackground> subtitleBackground;
  final Setting<SubtitleEdge> subtitleEdge;
  final Setting<SubtitleLook> subtitleLook;

  /// For videos without the first language, which the server keeps. Codes of three letters, or null for none.
  final List<Setting<String?>> otherAudioLanguages;
  final List<Setting<String?>> otherSubtitleLanguages;

  /// Of everything the app draws while the screen is in HDR, in percent of what it is otherwise.
  final Setting<int> hdrBrightness;

  /// How many seconds to see again of a video that was left a while ago.
  final Setting<int> resumeStepBack;
  final Map<MediaSegmentType, Setting<SegmentAction>> _segmentActions;

  Setting<SegmentAction> segmentAction(MediaSegmentType type) => _segmentActions[type]!;

  /// How long ago a series may have been watched to still be offered. 0 for any time.
  final Setting<int> nextUpDays;

  /// Whether series watched to the end are offered again.
  final Setting<bool> isRewatching;

  /// Whether Next up stands in one row with Continue watching. Only here, because the official apps cannot do that.
  final Setting<bool> isNextUpMerged;

  /// See [HomeRows].
  final Setting<List<PinnedRow>> pinnedRows;

  /// Whether the home screen has suggestions under its other rows.
  final Setting<bool> hasSuggestions;

  /// The library beside the home screen where there is room for only one. Null for what [Home.thirdPlaceIn] picks.
  final Setting<String?> thirdPlace;

  /// Which channels are listed. Only where the app can end while someone takes it to be open, see [Guide.filter].
  final Setting<ChannelFilter> channelFilter;

  /// See [HomeSuggestions].
  final Setting<KeptSuggestions> suggestions;

  /// What was searched for, the last one first.
  final Setting<List<String>> searches;

  /// The one that holds for [item] when somebody takes it along.
  Setting<Quality?> downloadQualityOf(BaseItemDto item) => item.isMusic ? musicDownloadQuality : downloadQuality;

  void rememberSearch(String term) =>
      searches.value = [term, ...searches.value.where((other) => other != term)].take(searchHistoryLimit).toList();

  /// By the ID of the series, the one chosen for last at the end.
  final Setting<Map<String, SeriesTracks>> _seriesTracks;

  /// What was chosen by hand for a series.
  SeriesTracks tracksOfSeries(String id) => _seriesTracks.value[id] ?? const SeriesTracks();

  void rememberTracks(String seriesId, SeriesTracks tracks) {
    final others = {..._seriesTracks.value}..remove(seriesId);
    _seriesTracks.value = {
      for (final MapEntry(:key, :value) in others.entries.skip(max(0, others.length + 1 - seriesMemoryLimit)))
        key: value,
      seriesId: tracks,
    };
  }

  Setting<FilterChoices> listChoices(String list) => Setting.json(
    _store,
    '$_accountId/list/$list/filter',
    initial: const FilterChoices(),
    read: (json) => json is Map<String, Object?> ? FilterChoices.fromJson(json) : null,
    write: (choices) => choices.toJson(),
  );

  Setting<bool> listTitles(String list) => Setting.flag(_store, '$_accountId/list/$list/titles', initial: true);
}

/// How one person wants texts, dates and times written.
class ReadingPreferences {
  ReadingPreferences(KeyValueStore store, String accountId)
    : language = Setting.text(store, '$accountId/language'),
      clock = Setting.choice(store, '$accountId/clock', ClockFormat.values, initial: ClockFormat.automatic),
      dates = Setting.choice(store, '$accountId/dates', DateOrder.values, initial: DateOrder.automatic);

  /// Empty for the language of the TV.
  final Setting<String> language;
  final Setting<ClockFormat> clock;
  final Setting<DateOrder> dates;

  /// Returns the function that stops listening.
  void Function() listen(void Function() onChange) {
    final stops = [
      for (final setting in <Setting<Object>>[language, clock, dates]) setting.listen((_) => onChange()),
    ];
    return () {
      for (final stop in stops) {
        stop();
      }
    };
  }
}
