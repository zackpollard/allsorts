import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/option_menu.dart';
import '../components/setting_list.dart';
import '../format.dart';
import '../i18n.dart';
import '../icons.dart';
import '../quality_words.dart';
import '../scope.dart';
import 'custom_quality.dart';

/// What stands in a list of qualities beside those that there are for everybody.
enum _Other { here, custom }

/// Offers the [choices], and at their end one that somebody puts together, for whom [putTogether] opens a page. What they
/// [last] had there stands beside it. A file that is [here] comes first, and is what is on when [isHereOn].
///
/// Returns null when dismissed, also from that page. Without a quality it is the file that is here.
Future<({Quality? quality})?> chooseQuality(
  BuildContext context, {
  required String title,
  required Quality current,
  required List<Quality> choices,
  String? Function(Quality quality)? explain,
  CustomQuality? last,
  Future<CustomQuality?> Function(BuildContext context)? putTogether,
  MediaSourceInfo? here,
  bool isHereOn = false,
}) async {
  final isCustomOn = !isHereOn && current.custom != null;
  final choice = await showOptions<Object>(
    context,
    title: title,
    selected: isHereOn ? _Other.here : (isCustomOn ? _Other.custom : current),
    options: [
      if (here != null) Option(value: _Other.here, label: t('on_this_device'), detail: describeHere(here)),
      for (final quality in choices)
        Option(value: quality, label: describeQuality(quality), detail: explain?.call(quality)),
      if (putTogether != null)
        Option(
          value: _Other.custom,
          label: isCustomOn ? describeQuality(current) : t('quality_custom'),
          detail: isCustomOn || last == null ? null : describeCustom(last),
        ),
    ],
  );
  switch (choice?.value) {
    case final Quality quality:
      return (quality: quality);
    case _Other.here:
      return (quality: null);
    case _Other.custom when context.mounted:
      final custom = await putTogether!(context);
      return custom == null ? null : (quality: Quality.custom(custom));
    case _:
      return null;
  }
}

/// A setting for whatever is watched in one place. Songs know nothing but how many bits they may take.
///
/// Where every byte costs something, it says what an hour takes, and how much that is at the most when the quality follows
/// the line: [mostByItself].
SettingRow qualityRow(Setting<Quality> setting, {required String label, int? mostByItself, bool isMusic = false}) =>
    SettingRow(
      label: label,
      icon: AppIcons.quality,
      setting: setting,
      detail: () => describeQuality(setting.value),
      onSelect: (context) async {
        final Session(:player, preferences: person) = SessionScope.of(context);
        final choice = await chooseQuality(
          context,
          title: label,
          current: setting.value,
          choices: _listQualities(isMusic ? musicQualitySteps : qualitySteps),
          explain: mostByItself == null ? null : (quality) => _describeHour(quality, mostByItself: mostByItself),
          last: person.customQuality.value,
          putTogether: isMusic ? null : (context) => _putTogetherForAll(context, setting.value),
        );
        if (choice?.quality case final Quality quality) {
          setting.value = quality;
          player.keepCustom(quality);
        }
      },
    );

List<Quality> _listQualities(List<int> steps) => [Quality.best, Quality.automatic, ...steps.map(Quality.upTo)];

String? _describeHour(Quality quality, {required int mostByItself}) => switch (quality) {
  Quality(isAutomatic: true) => t('data_an_hour_up_to', {'size': formatHour(mostByItself)}),
  Quality(:final int most) => describeHour(most),
  _ => null,
};

/// For every title, so nobody can say what comes of any of them.
Future<CustomQuality?> _putTogetherForAll(BuildContext context, Quality current) {
  final Session(:player, :library, preferences: person) = SessionScope.of(context);
  final forecaster = player.playback.newForecaster();
  return putQualityTogether(
    context,
    start: current.custom ?? person.customQuality.value ?? beginCustom(current: current),
    isReady: current.custom == null && person.customQuality.value != null,
    codecs: forecaster.listCodecs(),
    findSwitchedOff: () async {
      final video = await library.findVideo();
      final file = video?.mediaSources.firstOrNull;
      return file == null ? const {} : forecaster.findSwitchedOff(video!, file);
    },
  );
}

/// The same for the video that plays, with what the server will make of it.
Future<CustomQuality?> _putTogetherFor(BuildContext context) {
  final Session(:player, :profile, preferences: person) = SessionScope.of(context);
  final Playback(:isCodecSkipped, :state) = player.playback;
  final PlaybackState(:item, :source, :custom, :audioIndex, :quality) = state.value;
  final forecaster = player.playback.newForecaster();
  return putQualityTogether(
    context,
    start: custom ?? person.customQuality.value ?? beginCustom(current: quality, fileBitrate: source!.bitrate),
    isReady: custom == null && person.customQuality.value != null,
    codecs: forecaster.listCodecs(source),
    findSwitchedOff: () => forecaster.findSwitchedOff(item!, source!),
    foretell: (chosen) async {
      final forecast = await forecaster.ask(item!, source!, quality: chosen, audioIndex: audioIndex);
      return [
        ...describeForecast(forecast, chosen: chosen, file: source, isAdministrator: profile.isAdministrator),
        if (isCodecSkipped && chosen.custom?.codec == custom?.codec)
          t('forecast_slow', {'codec': formatCodec(custom!.codec!)}),
      ];
    },
  );
}

/// Whether there is anything to choose for the video that plays.
bool canChooseQuality(Session session) {
  final state = session.player.playback.state.value;
  return _isHere(session, state.item) ||
      (session.profile.policy?.enableVideoPlaybackTranscoding != false &&
          (state.custom != null || _listSteps(state).isNotEmpty));
}

/// Those below the file, and the one that counts.
List<int> _listSteps(PlaybackState state) =>
    listQualities(chosen: state.custom == null ? state.maxBitrate : null, fileBitrate: state.source?.bitrate);

bool _isHere(Session session, BaseItemDto? item) => item != null && session.player.playback.isHere(item.id!);

/// What the video that plays comes in.
String describePlayingQuality(Session session) {
  final playback = session.player.playback;
  final PlaybackState(:item, :quality) = playback.state.value;
  final here = playback.isFromHere ? playback.findFileHere(item!.id!) : null;
  return here == null ? describeQuality(quality) : [t('on_this_device'), ?describeHere(here)].join(' · ');
}

/// Lets somebody choose in what quality the video that plays comes. Only what is less than the file itself has is offered.
/// One that is on this device goes on from there until they want it from the server, if that is there.
Future<void> choosePlayingQuality(BuildContext context) async {
  final Session(:player, :profile, :isWithoutServer, preferences: person) = SessionScope.of(context);
  final playback = player.playback;
  final state = playback.state.value;
  final here = playback.findFileHere(state.item!.id!);
  final canConvert = profile.policy?.enableVideoPlaybackTranscoding != false;
  final isAlone = here != null && isWithoutServer.value;
  final choice = await chooseQuality(
    context,
    title: t('quality'),
    current: state.quality,
    choices: [if (canConvert && !isAlone) ..._listQualities(_listSteps(state)) else if (!isAlone) Quality.best],
    explain: (quality) => here != null && quality == Quality.best ? t('from_server') : null,
    last: person.customQuality.value,
    putTogether: canConvert && !isAlone && state.source != null ? _putTogetherFor : null,
    here: here,
    isHereOn: playback.isFromHere,
  );
  if (choice != null) {
    await (here == null ? player.setQuality(choice.quality) : player.playFromServer(choice.quality));
  }
}
