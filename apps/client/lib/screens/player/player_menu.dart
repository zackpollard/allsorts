import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/observe.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../quality_words.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../music/queue_panel.dart';
import '../open_item.dart';
import '../people_screen.dart';
import '../remote/device_panel.dart';
import '../remote/group_panel.dart';
import '../settings/playback_settings.dart';
import '../settings/subtitle_settings.dart';
import '../subtitle_files.dart';
import '../track_options.dart';
import '../unnoted.dart';
import 'about_panel.dart';
import 'playing_choices.dart';
import 'subtitle_timing.dart';

typedef _Menu = Future<void> Function(BuildContext context);

/// Further steps in the menu of subtitles, between the subtitles themselves.
enum _SubtitleStep { second, search, drawIn }

/// Everything someone can choose about the video that plays. Leaves out what the device, the video or
/// the server does not have to offer.
class PlayerMenu {
  PlayerMenu({
    required Session session,
    required PlaybackCapabilities Function() findCapabilities,
    required this.open,
    required this.onPanelGone,
    required this.say,
    required this.toggleInfo,
    required this.hasInfo,
  }) : _session = session,
       _findCapabilities = findCapabilities;

  final Session _session;
  final PlaybackCapabilities Function() _findCapabilities;

  /// Shows a menu, and picks up the controls again afterwards.
  final void Function(_Menu menu) open;

  /// Called when what follows leaves the side of the screen free.
  final VoidCallback onPanelGone;

  /// Shows a short message over the video.
  final void Function(String text) say;
  final VoidCallback toggleInfo;
  final bool Function() hasInfo;

  QueuePlayer get _player => _session.player;

  Playback get _playback => _player.playback;

  PlaybackState get _state => _playback.state.value;

  UserPolicy? get _policy => _session.profile.policy;

  /// The way out when subtitles that are pictures take long to come, or when there are some that only the server can show.
  bool get canDrawInSubtitles => _playback.canDrawInSubtitles && _policy?.enableVideoPlaybackTranscoding != false;

  bool get _canSearch => _session.profile.canManageSubtitles && (_state.item?.canFindSubtitles ?? false);

  /// [special] is what only this kind of video has. It comes right after the way back to live.
  List<RowAction> actionsWith(List<RowAction> special) => [
    if (_playback.isBehind)
      RowAction(label: t('go_to_live'), icon: AppIcons.liveTv, onSelect: () => unawaited(_player.catchUp())),
    ...special,
    ?_audio,
    ?_subtitles,
    ?_chapters,
    ?_previous,
    ?_next,
    ?_favorite,
    RowAction(label: t('more'), icon: AppIcons.more, onSelect: () => open(_showMore)),
  ];

  /// The few that fingers want most. The others are under More, together with the [lesser] ones of this kind of video.
  /// What comes before and after has buttons of its own where the controls are [isBelow] the picture.
  List<RowAction> actionsForFingers({
    List<RowAction> special = const [],
    List<RowAction> lesser = const [],
    required bool isBelow,
  }) {
    final isLive = special.isNotEmpty;
    final shown = [
      ...special,
      if (!isLive) ?_audio,
      if (!isLive || !isBelow) ?_subtitles,
      if (!isLive && isBelow) ?_speed,
      if (!isBelow) ...[?_queue, ?_next],
    ];
    final others = [
      ...lesser,
      if (isLive) ?_audio,
      if (isLive && isBelow) ?_subtitles,
      ?_chapters,
      if (!isBelow) ?_previous,
      ?_favorite,
    ];
    return [
      ...shown,
      RowAction(
        label: t('more'),
        icon: AppIcons.more,
        onSelect: () => open((context) => _showMore(context, others: others)),
      ),
    ];
  }

  RowAction? get _audio => _state.audioStreams.length > 1
      ? RowAction(label: t('audio'), icon: AppIcons.audio, onSelect: () => open(_chooseAudio))
      : null;

  RowAction? get _subtitles => _state.subtitleStreams.isNotEmpty || _canSearch
      ? RowAction(label: t('subtitles'), icon: AppIcons.subtitles, onSelect: () => open(_chooseSubtitles))
      : null;

  RowAction? get _speed => _findCapabilities().speeds.length > 1 && _player.canSetSpeed
      ? RowAction(label: t('speed'), icon: AppIcons.speed, onSelect: () => open(chooseSpeed))
      : null;

  RowAction? get _queue =>
      _hasQueue ? RowAction(label: t('queue'), icon: AppIcons.playlist, onSelect: () => open(_showQueue)) : null;

  RowAction? get _chapters => _player.chapters.value.length > 1
      ? RowAction(label: t('chapters'), icon: AppIcons.chapters, onSelect: () => open(chooseChapter))
      : null;

  RowAction? get _previous => _player.queue.state.value.before == null
      ? null
      : RowAction(label: t('previous'), icon: AppIcons.previous, onSelect: () => unawaited(_player.previous()));

  RowAction? get _next => switch (_player.queue.state.value.after) {
    final QueueEntry next => RowAction(
      label: next.item.type == BaseItemKind.episode ? t('next_episode') : t('next'),
      icon: AppIcons.next,
      onSelect: () => unawaited(_player.next()),
    ),
    null => null,
  };

  RowAction? get _favorite => switch (_state.item) {
    final BaseItemDto item => RowAction(
      label: item.isFavorite ? t('favorite_remove') : t('favorite_add'),
      icon: item.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
      isIconOnly: true,
      onSelect: () => unawaited(_toggleFavorite(item)),
    ),
    null => null,
  };

  bool get _hasQueue => !_state.isLive && _player.queue.state.value.entries.length > 1;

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
      options: trackOptions(_session, _state.audioStreams, selected: _state.audioIndex),
    );
    if (choice != null) {
      await _player.selectAudio(choice.value);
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
        ...trackOptions(_session, _state.subtitleStreams, selected: _state.subtitleIndex),
        if (second.isNotEmpty)
          Option(
            value: _SubtitleStep.second,
            label: t('second_subtitles'),
            detail:
                second.where((stream) => stream.index == _state.secondSubtitleIndex).firstOrNull?.displayTitle ??
                t('off'),
            icon: AppIcons.language,
          ),
        if (canDrawInSubtitles)
          Option(
            value: _SubtitleStep.drawIn,
            label: t('draw_in_subtitles'),
            detail: t('draw_in_subtitles_detail'),
            icon: AppIcons.server,
          ),
        if (_canSearch) Option(value: _SubtitleStep.search, label: t('search_subtitles'), icon: AppIcons.search),
      ],
    );
    switch (choice?.value) {
      case final int index:
        await _player.selectSubtitle(index == noSubtitles ? null : index);
      case _SubtitleStep.second when context.mounted:
        await _chooseSecondSubtitles(context);
      case _SubtitleStep.search when context.mounted:
        await findSubtitles(context, _state.item!, _state.source!);
      case _SubtitleStep.drawIn:
        await _playback.drawInSubtitles();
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
        ...trackOptions(_session, _secondSubtitles, selected: _state.secondSubtitleIndex),
      ],
    );
    if (choice != null) {
      await _player.selectSecondSubtitle(choice.value == noSubtitles ? null : choice.value);
    }
  }

  Future<void> _showMore(BuildContext context, {List<RowAction> others = const []}) async {
    final state = _state;
    final queue = _player.queue.state.value;
    final versions = state.item?.mediaSources ?? const [];
    final device = ServicesScope.of(context).preferences;
    final shift = _playback.canShiftSubtitles ? _playback.subtitleOffset.value : Duration.zero;
    Option<_Menu> option(_Menu menu, String label, IconData icon, [String? detail]) =>
        Option(value: menu, label: label, icon: icon, detail: detail);

    final choice = await showOptions(
      context,
      title: t('more'),
      options: [
        for (final RowAction(:label, :icon, :detail, :onSelect) in others)
          option((_) async => onSelect(), label, icon!, detail),
        if (state.item case final BaseItemDto item when hasStory(item))
          option(_showAbout, t('about_title'), AppIcons.info),
        if (_hasQueue)
          option(
            _showQueue,
            t('queue'),
            AppIcons.playlist,
            t('queue_position', {'number': queue.index + 1, 'count': queue.entries.length}),
          ),
        if (versions.length > 1) option(_chooseVersion, t('version'), AppIcons.movie, state.source?.name),
        if (_policy?.enableVideoPlaybackTranscoding != false &&
            listQualities(chosen: state.maxBitrate, fileBitrate: state.source?.bitrate).isNotEmpty)
          option(_chooseQuality, t('quality'), AppIcons.quality, describeQuality(state.quality)),
        if (canChooseSpeed(context)) option(chooseSpeed, t('speed'), AppIcons.speed, describeSpeed(state.speed)),
        if (_findCapabilities().pictureShapes.length > 1)
          option(
            _choosePictureShape,
            t('picture_size'),
            AppIcons.aspectRatio,
            _describeShape(device.pictureShape.value),
          ),
        option(
          _changeSubtitles,
          t('subtitle_look'),
          AppIcons.subtitles,
          shift == Duration.zero ? null : describeSubtitleOffset(shift),
        ),
        if (!state.isLive) option(_chooseRepeat, t('repeat'), AppIcons.repeat, _describeRepeat(queue.repeat)),
        option(chooseSleep, t('sleep_timer'), AppIcons.sleep, describeSleep(context) ?? t('off')),
        option(openDevices, t('play_on'), AppIcons.cast),
        if (_session.syncPlay.canJoin)
          option(openGroups, t('watch_together'), AppIcons.group, _session.syncPlay.group.value?.name),
        option(_switchPerson, t('switch_person'), AppIcons.switchPerson, _session.account.userName),
        if (_session.canGoUnnoted)
          option(_switchUnnoted, t('unnoted'), AppIcons.visibilityOff, t(_player.isUnnoted.value ? 'on' : 'off')),
        if (_player.deliveries.isNotEmpty)
          option(chooseDelivery, t('how_played'), AppIcons.server, _describeDelivery(_playback.chosenDelivery)),
        option(_switchInfo, t('playback_info'), AppIcons.statistics, t(hasInfo() ? 'on' : 'off')),
      ],
    );
    if (choice != null && context.mounted) {
      await choice.value(context);
    }
  }

  Future<void> _showQueue(BuildContext context) async {
    final chosen = await showPanel<QueueEntry>(
      context,
      title: null,
      builder: (context) => QueuePanel(
        player: _player,
        onSelect: (entry) => Navigator.of(context).pop(entry),
        titleStyle: TextStyles.title,
      ),
    );
    if (chosen != null && chosen != _player.queue.state.value.current) {
      await _player.goTo(chosen);
    }
  }

  Future<void> _showAbout(BuildContext context) =>
      showAboutTitle(context, _state.item!, onPerson: (person) => unawaited(_showPerson(context, person)));

  /// Covers the video, which waits meanwhile and then goes on. The others in a group do not have to wait.
  Future<void> _showPerson(BuildContext context, BaseItemDto person) async {
    final id = _state.item?.id;
    final isWaiting = _player.isMoving && _player.director == null;
    if (isWaiting) {
      unawaited(_player.pause());
    }
    await Navigator.of(context).push(pageOf(context, person));
    if (isWaiting && _state.item?.id == id) {
      unawaited(_player.unpause());
    }
  }

  /// What follows covers the video, so it waits for whoever stays after all. The others in a group do not have to.
  Future<void> _switchPerson(BuildContext context) => choosePerson(
    context,
    onChoice: () {
      if (_player.director == null) {
        unawaited(_player.pause());
      }
    },
  );

  Future<void> _switchUnnoted(BuildContext context) async => switchUnnoted(context);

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
    final video = source.videoStream;
    return [
      if (video != null) ...formatPicture(video).map((fact) => fact.text),
      if (video?.codec case final String codec) formatCodec(codec),
      if (source.size case final int size) formatSize(size),
    ].join('  ·  ');
  }

  Future<void> _chooseQuality(BuildContext context) async {
    final choice = await chooseQuality(context, _state.quality, fileBitrate: _state.source?.bitrate);
    if (choice != null) {
      await _player.setQuality(choice);
    }
  }

  /// For a video that plays badly, or not at all.
  Future<void> chooseDelivery(BuildContext context) async {
    final choice = await showOptions(
      context,
      title: t('how_played'),
      selected: (way: _playback.chosenDelivery),
      options: [
        for (final way in [null, ..._player.deliveries])
          Option(
            value: (way: way),
            label: _describeDelivery(way),
            detail: switch (way) {
              Delivery.repackaged => t('repackaged_detail'),
              Delivery.converted => t('converted_detail'),
              _ => null,
            },
          ),
      ],
    );
    if (choice != null) {
      await _player.selectDelivery(choice.value.way);
    }
  }

  static String _describeDelivery(Delivery? way) => switch (way) {
    null => t('automatic'),
    Delivery.original => t('info_original'),
    Delivery.repackaged => t('info_repackaged'),
    Delivery.converted => t('music_converted'),
  };

  Future<void> _choosePictureShape(BuildContext context) => _choose(
    context,
    title: t('picture_size'),
    choices: _findCapabilities().pictureShapes,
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

  Future<void> _changeSubtitles(BuildContext context) async {
    final platform = ServicesScope.of(context).platform;
    final isTiming = await showPanel<bool>(
      context,
      title: t('subtitle_look'),
      builder: (panel) => Observe(
        _playback.styledSubtitles,
        builder: (_, styled) => SettingList(
          rows: [
            if (_playback.canShiftSubtitles)
              SettingRow(
                label: t('subtitle_timing'),
                icon: AppIcons.timer,
                detail: () => describeSubtitleOffset(_playback.subtitleOffset.value),
                onSelect: (_) => Navigator.of(panel).pop(true),
              ),
            if (_playback.areSubtitlesStyled) styledLookRow(_session.preferences),
            ...subtitleLookRows(_session.preferences, platform, haveOwnLook: styled != null),
          ],
        ),
      ),
    );
    if (isTiming != null && context.mounted) {
      onPanelGone();
      await adjustSubtitleTiming(context, _playback);
    }
  }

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
