import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../remote/group_panel.dart';
import '../settings/language_choice.dart';
import '../settings/playback_settings.dart';
import '../settings/subtitle_settings.dart';
import 'subtitle_timing.dart';

typedef _Menu = Future<void> Function(BuildContext context);

/// Further steps in the menu of subtitles, between the subtitles themselves.
enum _SubtitleStep { second, search }

/// Everything someone can choose about the video that plays. Leaves out what the device, the video or
/// the server does not have to offer.
class PlayerMenu {
  PlayerMenu({
    required Session session,
    required PlaybackCapabilities capabilities,
    required this.open,
    required this.onPanelGone,
    required this.say,
    required this.toggleInfo,
    required this.hasInfo,
  }) : _session = session,
       _capabilities = capabilities;

  final Session _session;
  final PlaybackCapabilities _capabilities;

  /// Shows a menu, and picks up the controls again afterwards.
  final void Function(_Menu menu) open;

  /// Called when what follows leaves the side of the screen free.
  final VoidCallback onPanelGone;

  /// Shows a short message over the video.
  final void Function(String text) say;
  final VoidCallback toggleInfo;
  final bool Function() hasInfo;

  /// The language of the last search, because one search is rarely enough.
  String? _language;

  QueuePlayer get _player => _session.player;

  Playback get _playback => _player.playback;

  PlaybackState get _state => _playback.state.value;

  UserPolicy? get _policy => _session.profile.policy;

  bool get _canSearch => (_policy?.enableSubtitleManagement ?? false) || (_policy?.isAdministrator ?? false);

  List<RowAction> get actions {
    final queue = _player.queue.state.value;
    final item = _state.item;
    return [
      if (_playback.isBehind)
        RowAction(label: t('go_to_live'), icon: AppIcons.liveTv, onSelect: () => unawaited(_player.catchUp())),
      if (_state.audioStreams.length > 1)
        RowAction(label: t('audio'), icon: AppIcons.audio, onSelect: () => open(_chooseAudio)),
      if (_state.subtitleStreams.isNotEmpty || _canSearch)
        RowAction(label: t('subtitles'), icon: AppIcons.subtitles, onSelect: () => open(_chooseSubtitles)),
      if (_player.chapters.value.length > 1)
        RowAction(label: t('chapters'), icon: AppIcons.chapters, onSelect: () => open(_chooseChapter)),
      if (queue.before != null)
        RowAction(label: t('previous'), icon: AppIcons.previous, onSelect: () => unawaited(_player.previous())),
      if (queue.after case final QueueEntry next)
        RowAction(
          label: next.item.type == BaseItemKind.episode ? t('next_episode') : t('next'),
          icon: AppIcons.next,
          onSelect: () => unawaited(_player.next()),
        ),
      if (item != null)
        RowAction(
          label: item.isFavorite ? t('favorite_remove') : t('favorite_add'),
          icon: item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
          isIconOnly: true,
          onSelect: () => unawaited(_toggleFavorite(item)),
        ),
      RowAction(label: t('more'), icon: AppIcons.more, onSelect: () => open(_showMore)),
    ];
  }

  Future<void> _toggleFavorite(BaseItemDto item) async {
    try {
      final data = await _session.library.setFavorite(item.id!, isFavorite: !item.isFavorite);
      _playback.updateItem(BaseItemDto({...item.json, 'UserData': data.json}));
    } on Exception {
      say(t('error_unexpected'));
    }
  }

  Future<void> _chooseAudio(BuildContext context) async {
    final choice = await showOptions(
      context,
      title: t('audio'),
      selected: _state.audioIndex,
      options: _trackOptions(_state.audioStreams),
    );
    if (choice != null) {
      await _playback.selectAudio(choice.value);
    }
  }

  Future<void> _chooseSubtitles(BuildContext context) async {
    final second = _secondSubtitles;
    final choice = await showOptions<Object>(
      context,
      title: t('subtitles'),
      selected: _state.subtitleIndex ?? noSubtitles,
      options: [
        Option(value: noSubtitles, label: t('off')),
        ..._trackOptions(_state.subtitleStreams),
        if (second.isNotEmpty)
          Option(
            value: _SubtitleStep.second,
            label: t('second_subtitles'),
            detail:
                second.where((stream) => stream.index == _state.secondSubtitleIndex).firstOrNull?.displayTitle ??
                t('off'),
            icon: AppIcons.language,
          ),
        if (_canSearch) Option(value: _SubtitleStep.search, label: t('search_subtitles'), icon: AppIcons.search),
      ],
    );
    switch (choice?.value) {
      case final int index:
        await _playback.selectSubtitle(index == noSubtitles ? null : index);
      case _SubtitleStep.second when context.mounted:
        await _chooseSecondSubtitles(context);
      case _SubtitleStep.search when context.mounted:
        await _searchSubtitles(context);
      case _:
        break;
    }
  }

  /// What can be shown together with the subtitles that are on.
  List<MediaStream> get _secondSubtitles {
    final first = _state.subtitleStream;
    return first == null || !_playback.canPair(first)
        ? const []
        : [..._state.subtitleStreams.where((stream) => stream.index != first.index && _playback.canPair(stream))];
  }

  Future<void> _chooseSecondSubtitles(BuildContext context) async {
    final choice = await showOptions(
      context,
      title: t('second_subtitles'),
      selected: _state.secondSubtitleIndex ?? noSubtitles,
      options: [
        Option(value: noSubtitles, label: t('off')),
        ..._trackOptions(_secondSubtitles),
      ],
    );
    if (choice != null) {
      await _playback.selectSecondSubtitle(choice.value == noSubtitles ? null : choice.value);
    }
  }

  Future<void> _searchSubtitles(BuildContext context) async {
    final language = await chooseLanguage(
      context,
      _session,
      title: t('search_subtitles'),
      selected: _language ?? _session.profile.subtitleLanguage.value,
    );
    if (language == null || !context.mounted) {
      return;
    }

    _language = language;
    final search = SubtitleSearch(client: _session.client, library: _session.library, playback: _playback);
    final found = await showPanel<RemoteSubtitleInfo>(
      context,
      title: t('search_subtitles'),
      builder: (context) => LoadView(
        load: () => search.find(language),
        builder: (context, results) => results.isEmpty
            ? Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Text(t('nothing_found'), style: TextStyles.body),
              )
            : OptionList(
                isAutofocused: true,
                onSelect: (option) => Navigator.of(context).pop(option.value),
                options: [
                  for (final result in results)
                    Option(value: result, label: result.name ?? '', detail: _describeResult(result)),
                ],
              ),
      ),
    );
    if (found == null) {
      return;
    }

    say(t('subtitles_fetching'));
    try {
      say(await search.add(found) ? t('subtitles_added') : t('subtitles_late'));
    } on Exception {
      say(t('subtitles_refused'));
    }
  }

  String _describeResult(RemoteSubtitleInfo result) => [
    if (result.isHashMatch ?? false) t('subtitles_exact_match'),
    ?result.providerName,
    ?result.format?.toUpperCase(),
    if (result.downloadCount case final int count) plural('downloads', count),
  ].join('  ·  ');

  Future<void> _chooseChapter(BuildContext context) async {
    final chapters = _player.chapters.value;
    const picture = Size(120, 68);
    final choice = await showOptions(
      context,
      title: t('chapters'),
      rowHeight: 84,
      selected: chapters.indexAt(_playback.position.value),
      options: [
        for (final (index, chapter) in chapters.indexed)
          Option(
            value: index,
            label: chapter.name,
            detail: formatClock(chapter.start),
            picture: ClipRRect(
              borderRadius: BorderRadius.circular(Sizes.radius / 2),
              child: SizedBox.fromSize(
                size: picture,
                child: ArtworkImage(artwork: chapter.picture, width: picture.width, icon: AppIcons.movie),
              ),
            ),
          ),
      ],
    );
    if (choice != null) {
      await _player.seekTo(chapters[choice.value].start);
    }
  }

  Future<void> _showMore(BuildContext context) async {
    final state = _state;
    final versions = state.item?.mediaSources ?? const [];
    final device = ServicesScope.of(context).preferences;
    final canShift = state.subtitleStream != null && _playback.canPair(state.subtitleStream!);
    Option<_Menu> option(_Menu menu, String label, IconData icon, [String? detail]) =>
        Option(value: menu, label: label, icon: icon, detail: detail);

    final choice = await showOptions(
      context,
      title: t('more'),
      options: [
        if (versions.length > 1) option(_chooseVersion, t('version'), AppIcons.movie, state.source?.name),
        if (_policy?.enableVideoPlaybackTranscoding != false &&
            listQualities(chosen: state.maxBitrate, fileBitrate: state.source?.bitrate).isNotEmpty)
          option(_chooseQuality, t('quality'), AppIcons.quality, describeQuality(state.maxBitrate)),
        if (_capabilities.speeds.length > 1 && _player.canSetSpeed && !state.isLive)
          option(_chooseSpeed, t('speed'), AppIcons.speed, _describeSpeed(state.speed)),
        if (_capabilities.pictureShapes.length > 1)
          option(
            _choosePictureShape,
            t('picture_size'),
            AppIcons.aspectRatio,
            _describeShape(device.pictureShape.value),
          ),
        if (canShift)
          option(
            _adjustTiming,
            t('subtitle_timing'),
            AppIcons.timer,
            describeSubtitleOffset(_playback.subtitleOffset.value),
          ),
        option(_changeSubtitleLook, t('subtitle_look'), AppIcons.subtitles),
        if (!state.isLive)
          option(_chooseRepeat, t('repeat'), AppIcons.repeat, _describeRepeat(_player.queue.state.value.repeat)),
        if (_session.syncPlay.canJoin)
          option(openGroups, t('watch_together'), AppIcons.group, _session.syncPlay.group.value?.name),
        option(_switchInfo, t('playback_info'), AppIcons.info, t(hasInfo() ? 'on' : 'off')),
      ],
    );
    if (choice != null && context.mounted) {
      await choice.value(context);
    }
  }

  Future<void> _adjustTiming(BuildContext context) {
    onPanelGone();
    return adjustSubtitleTiming(context, _playback);
  }

  Future<void> _switchInfo(BuildContext context) async => toggleInfo();

  Future<void> _chooseVersion(BuildContext context) async {
    final choice = await showOptions(
      context,
      title: t('version'),
      selected: _state.source?.id,
      options: [
        for (final source in _state.item!.mediaSources)
          Option(value: source.id!, label: source.name ?? source.id!, detail: _describeVersion(source)),
      ],
    );
    if (choice != null) {
      await _player.selectVersion(choice.value);
    }
  }

  String _describeVersion(MediaSourceInfo source) {
    final video = source.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
    return [
      if (video != null) ?formatResolution(video),
      if (video?.videoRange == VideoRange.hdr) 'HDR',
      ?video?.codec?.toUpperCase(),
      if (source.size case final int size) formatSize(size),
    ].join('  ·  ');
  }

  Future<void> _chooseQuality(BuildContext context) async {
    final choice = await chooseQuality(context, _state.maxBitrate, fileBitrate: _state.source?.bitrate);
    if (choice != null) {
      await _player.setQuality(choice.value);
    }
  }

  Future<void> _chooseSpeed(BuildContext context) => _choose(
    context,
    title: t('speed'),
    choices: _capabilities.speeds,
    current: _state.speed,
    describe: _describeSpeed,
    onSelect: (speed) => unawaited(_player.setSpeed(speed)),
  );

  Future<void> _choosePictureShape(BuildContext context) => _choose(
    context,
    title: t('picture_size'),
    choices: _capabilities.pictureShapes,
    current: ServicesScope.of(context).preferences.pictureShape.value,
    describe: _describeShape,
    onSelect: _player.setPictureShape,
  );

  Future<void> _chooseRepeat(BuildContext context) => _choose(
    context,
    title: t('repeat'),
    choices: const [RepeatMode.repeatNone, RepeatMode.repeatOne, RepeatMode.repeatAll],
    current: _player.queue.state.value.repeat,
    describe: _describeRepeat,
    onSelect: _player.queue.setRepeat,
  );

  Future<void> _changeSubtitleLook(BuildContext context) => showPanel<void>(
    context,
    title: t('subtitle_look'),
    builder: (_) => SettingList(rows: subtitleLookRows(_session.preferences)),
  );

  Future<void> _choose<T extends Object>(
    BuildContext context, {
    required String title,
    required List<T> choices,
    required T current,
    required String Function(T) describe,
    required ValueChanged<T> onSelect,
  }) async {
    final choice = await showOptions(
      context,
      title: title,
      selected: current,
      options: [for (final choice in choices) Option(value: choice, label: describe(choice))],
    );
    if (choice != null) {
      onSelect(choice.value);
    }
  }

  List<Option<int>> _trackOptions(List<MediaStream> streams) => [
    for (final stream in streams)
      Option(value: stream.index!, label: stream.displayTitle ?? stream.language ?? '${stream.index}'),
  ];

  static String _describeSpeed(double speed) => speed == 1 ? t('speed_normal') : '${formatShort(speed, decimals: 2)}×';

  static String _describeShape(PictureShape shape) => switch (shape) {
    PictureShape.fit => t('picture_fit'),
    PictureShape.zoom => t('picture_zoom'),
    PictureShape.stretch => t('picture_stretch'),
  };

  static String _describeRepeat(RepeatMode mode) => switch (mode) {
    RepeatMode.repeatOne => t('repeat_this'),
    RepeatMode.repeatAll => t('repeat_queue'),
    _ => t('off'),
  };
}
