import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/dialog.dart';
import '../../components/option_menu.dart';
import '../../components/question.dart';
import '../../components/toasts.dart';
import '../../components/whole_view.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import '../attempt.dart';
import '../item_menu.dart';
import 'channel_screen.dart';
import 'programme_screen.dart';
import 'programme_sheet.dart';
import 'recording_options.dart';
import 'series_rule_screen.dart';

void openChannel(BuildContext context, String channelId) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(ChannelScreen(channelId: channelId))));

void openProgramme(BuildContext context, String programmeId) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(ProgrammeScreen(programmeId: programmeId))));

void openSeriesRule(BuildContext context, String ruleId) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(SeriesRuleScreen(ruleId: ruleId))));

Future<void> watchChannel(BuildContext context, BaseItemDto channel) => SessionScope.of(context).watch.goTo(channel);

/// Turns a channel on, or shows what is on it to someone who may not watch.
void selectChannel(BuildContext context, BaseItemDto channel) =>
    _canWatch(context) ? unawaited(watchChannel(context, channel)) : openChannel(context, channel.id!);

/// Shows what is on now, and tells about what comes later. A finger is asked first, see [showProgrammeSheet].
void selectProgramme(BuildContext context, Programme programme) {
  if (_isByFinger(context)) {
    unawaited(showProgrammeSheet(context, programme));
  } else if (_isOnFor(context, programme)) {
    unawaited(watchProgramme(context, programme));
  } else {
    openProgramme(context, programme.id);
  }
}

/// Tells about something that is or will be recorded. What was set by hand is no programme, and has nothing but options.
void openPlanned(BuildContext context, Programme programme) {
  if (programme.id == programme.timerId) {
    if (SessionScope.of(context).liveTv.canRecord) {
      unawaited(showRecordingOptions(context, programme.timerId!));
    }
  } else if (_isByFinger(context)) {
    unawaited(showProgrammeSheet(context, programme));
  } else {
    openProgramme(context, programme.id);
  }
}

void showPlannedMenu(BuildContext context, Programme programme) => programme.id == programme.timerId
    ? openPlanned(context, programme)
    : unawaited(showProgrammeMenu(context, programme));

bool _isByFinger(BuildContext context) => Hands.of(context)?.hasFinger ?? false;

/// Opens a channel, a programme or a recording in the making. Returns whether [item] is one of those.
bool openBroadcast(BuildContext context, BaseItemDto item) {
  final programme = item.isProgramme ? Programme.of(item) : null;
  if (item.isTvChannel) {
    selectChannel(context, item);
  } else if (programme != null) {
    selectProgramme(context, programme);
  } else if (item.isProgramme) {
    openProgramme(context, item.id!);
  } else if (item.isRecordingNow && _canWatch(context)) {
    unawaited(SessionScope.of(context).player.play(item));
  } else {
    return false;
  }
  return true;
}

/// For the play key. Returns whether there was something to watch.
bool playBroadcast(BuildContext context, BaseItemDto item) =>
    isBroadcastOn(context, item) && openBroadcast(context, item);

/// Whether it is a channel, or on one right now, for someone who may watch that.
bool isBroadcastOn(BuildContext context, BaseItemDto item) {
  final programme = item.isProgramme ? Programme.of(item) : null;
  return item.isTvChannel && _canWatch(context) || programme != null && _isOnFor(context, programme);
}

bool _canWatch(BuildContext context) => SessionScope.of(context).profile.canPlayMedia;

bool _isOnFor(BuildContext context, Programme programme) =>
    _canWatch(context) && programme.isOnAt(SessionScope.of(context).liveTv.now());

/// Shows the channel a programme is on. One that is being recorded can also be seen from its beginning.
Future<void> watchProgramme(BuildContext context, Programme programme) async {
  if (!programme.isRecordingAt(SessionScope.of(context).liveTv.now())) {
    return _watchChannelOf(context, programme);
  }

  final isFromStart = await askQuestion(
    context,
    title: programme.name,
    detail: t('recording_running'),
    answers: [(t('watch_live'), false), (t('watch_from_start'), true)],
  );
  if (isFromStart != null && context.mounted) {
    await (isFromStart ? watchFromStart(context, programme) : _watchChannelOf(context, programme));
  }
}

Future<void> _watchChannelOf(BuildContext context, Programme programme) =>
    SessionScope.of(context).watch.goToProgramme(programme);

/// Opens the recording that is being made of [programme], unless someone goes elsewhere before the server has found it.
Future<void> watchFromStart(BuildContext context, Programme programme) {
  final Session(:watch, :player, :liveTv) = SessionScope.of(context);
  final toasts = ServicesScope.of(context).toasts;
  final page = ModalRoute.of(context);
  (String?, int) look() => (watch.channel.value?.id, watch.picks.value);
  final before = look();
  bool isWanted() => context.mounted && (page?.isCurrent ?? true) && look() == before;
  void say(String text) => toasts.show(Toast(text, subject: 'recording'));

  return attempt(context, () async {
    var recording = await liveTv.findRunningRecording(programme);
    if (recording == null && isWanted()) {
      say(t('recording_starting'));
      recording = await liveTv.waitForRecording(programme, isWanted: isWanted);
    }
    if (!isWanted()) {
      return;
    }

    if (recording == null) {
      say(t('recording_no_start'));
    }
    unawaited(recording == null ? watch.goToProgramme(programme) : player.play(recording));
  });
}

/// What can be done with a programme, wherever it is shown. A page about it leaves out the way to itself.
///
/// [watch] says in other words that it shows what is on. A recording is there [recordedSince].
List<ItemAction> programmeActions(
  BuildContext context,
  Programme programme, {
  bool isOwnPage = false,
  String? watch,
  DateTime? recordedSince,
}) {
  final isOn = _isOnFor(context, programme);
  final isRecording = programme.isRecordingAt(SessionScope.of(context).liveTv.now());
  return [
    if (isOn) _watchAction(context, programme, label: watch ?? t(isRecording ? 'watch_live' : 'watch'), isMain: true),
    if (isOn && isRecording) _fromStartAction(context, programme, since: recordedSince),
    ...recordingItemActions(context, programme),
    if (!isOwnPage)
      ItemAction(label: t('open_details'), icon: AppIcons.info, onSelect: () => openProgramme(context, programme.id)),
    if (programme.channelId.isNotEmpty)
      ItemAction(
        label: t('channel_open'),
        icon: AppIcons.liveTv,
        onSelect: () => openChannel(context, programme.channelId),
      ),
  ];
}

/// The two ways to watch something that is being recorded. The recording can go on after the end of it.
List<ItemAction> runningActions(BuildContext context, Programme programme) => [
  if (_canWatch(context)) _fromStartAction(context, programme),
  if (_isOnFor(context, programme)) _watchAction(context, programme, label: t('watch_live')),
];

ItemAction _watchAction(BuildContext context, Programme programme, {required String label, bool isMain = false}) =>
    ItemAction(label: label, icon: AppIcons.play, isMain: isMain, onSelect: () => _watchChannelOf(context, programme));

ItemAction _fromStartAction(BuildContext context, Programme programme, {DateTime? since}) => ItemAction(
  label: t('watch_from_start'),
  icon: AppIcons.replay,
  detail: since == null ? null : t('recorded_since', {'time': formatTime(since.toLocal())}),
  onSelect: () => watchFromStart(context, programme),
);

/// What can be done about the recording of a programme. Nothing, for those who may not.
List<ItemAction> recordingItemActions(BuildContext context, Programme programme) {
  final liveTv = SessionScope.of(context).liveTv;
  return [
    for (final action in recordingActions(programme, now: liveTv.now(), canRecord: liveTv.canRecord))
      _recordingAction(context, action, programme),
  ];
}

ItemAction _recordingAction(BuildContext context, RecordingAction action, Programme programme) {
  final liveTv = SessionScope.of(context).liveTv;
  final isOn = programme.isOnAt(liveTv.now());
  return switch (action) {
    RecordingAction.record => ItemAction(
      label: t('record'),
      icon: AppIcons.record,
      isMain: !_isOnFor(context, programme),
      onSelect: () => attempt(
        context,
        () => liveTv.record(programme.id),
        done: isOn ? t('recording_started') : t('recording_planned'),
      ),
    ),
    RecordingAction.recordSeries => ItemAction(
      label: t('record_series'),
      icon: AppIcons.recordSeries,
      onSelect: () => attempt(context, () => liveTv.recordSeries(programme.id), done: t('series_recording_planned')),
    ),
    RecordingAction.stop => ItemAction(
      label: t('recording_stop'),
      icon: AppIcons.stop,
      onSelect: () => stopRecording(context, programme.timerId!),
    ),
    RecordingAction.cancel => ItemAction(
      label: t('recording_cancel'),
      icon: AppIcons.close,
      onSelect: () => cancelRecording(context, programme.timerId!),
    ),
    RecordingAction.options => ItemAction(
      label: t('recording_options'),
      icon: AppIcons.timer,
      onSelect: () => showRecordingOptions(context, programme.timerId!),
    ),
    RecordingAction.seriesOptions => ItemAction(
      label: t('series_recording_options'),
      icon: AppIcons.recordSeries,
      onSelect: () => openSeriesRule(context, programme.seriesTimerId!),
    ),
    RecordingAction.cancelSeries => ItemAction(
      label: t('series_recording_cancel'),
      icon: AppIcons.close,
      onSelect: () => cancelSeriesRule(context, programme.seriesTimerId!, name: programme.name),
    ),
  };
}

Future<bool> cancelSeriesRule(BuildContext context, String ruleId, {required String name}) async {
  final liveTv = SessionScope.of(context).liveTv;
  final isSure = await confirm(
    context,
    question: t('series_recording_cancel_question', {'name': name}),
    detail: t('series_recording_cancel_detail'),
    yes: t('series_recording_cancel'),
    isGrave: true,
  );
  return isSure &&
      context.mounted &&
      await attempt(context, () => liveTv.cancelSeriesRule(ruleId), done: t('series_recording_cancelled'));
}

List<ItemAction> channelActions(BuildContext context, BaseItemDto channel, {bool isOwnPage = false}) {
  final library = SessionScope.of(context).library;
  return [
    if (_canWatch(context))
      ItemAction(label: t('watch'), icon: AppIcons.play, isMain: true, onSelect: () => watchChannel(context, channel)),
    ItemAction(
      label: channel.isFavorite ? t('favorite_remove') : t('favorite_add'),
      icon: channel.isFavorite ? AppIcons.favorite : AppIcons.favoriteBorder,
      onSelect: () => attempt(context, () => library.setFavorite(channel.id!, isFavorite: !channel.isFavorite)),
    ),
    if (!isOwnPage)
      ItemAction(
        label: t('channel_programmes'),
        icon: AppIcons.guide,
        onSelect: () => openChannel(context, channel.id!),
      ),
  ];
}

Future<void> showProgrammeMenu(BuildContext context, Programme programme) {
  final page = WholeView.around(context);
  return _isByFinger(context)
      ? showProgrammeSheet(page, programme)
      : showActionMenu(page, title: programme.name, actions: programmeActions(page, programme));
}

/// For something on TV that is shown among other things. Returns whether [item] is that.
bool showBroadcastMenu(BuildContext context, BaseItemDto item) {
  final programme = item.isProgramme ? Programme.of(item) : null;
  if (item.isTvChannel) {
    unawaited(showChannelMenu(context, item));
  } else if (programme != null) {
    unawaited(showProgrammeMenu(context, programme));
  } else if (item.isRecordingNow && item.timerId != null) {
    unawaited(_showRecordingMenu(context, item.timerId!));
  } else {
    return false;
  }
  return true;
}

/// A recording in the making says little about itself. Its timer knows the programme and the channel.
Future<void> _showRecordingMenu(BuildContext context, String timerId) {
  final liveTv = SessionScope.of(context).liveTv;
  return attempt(context, () async {
    final programme = Programme.ofTimer(await liveTv.getTimer(timerId));
    if (programme != null && context.mounted) {
      unawaited(showProgrammeMenu(context, programme));
    }
  });
}

Future<void> showChannelMenu(BuildContext context, BaseItemDto channel) =>
    showActionMenu(context, title: channel.name ?? '', actions: channelActions(context, channel));

/// Without sport and news. The server finds no channels for those.
const _channelFilters = [
  ChannelFilter.all,
  ChannelFilter.favorites,
  ChannelFilter.movies,
  ChannelFilter.series,
  ChannelFilter.kids,
];

String describeChannelFilter(ChannelFilter filter) => switch (filter) {
  ChannelFilter.favorites => t('channels_favorites'),
  ChannelFilter.movies => t('channels_movies'),
  ChannelFilter.series => t('channels_series'),
  ChannelFilter.kids => t('channels_kids'),
  _ => t('channels_all'),
};

/// What stands where [filter] leaves no channels.
String describeNoChannels(ChannelFilter filter) => switch (filter) {
  ChannelFilter.all => t('channels_none'),
  ChannelFilter.favorites => t('favorites_hint'),
  _ => t('list_no_match'),
};

Future<ChannelFilter?> chooseChannelFilter(BuildContext context, ChannelFilter selected) async => (await showOptions(
  context,
  title: t('channels'),
  selected: selected,
  options: [for (final filter in _channelFilters) Option(value: filter, label: describeChannelFilter(filter))],
))?.value;
