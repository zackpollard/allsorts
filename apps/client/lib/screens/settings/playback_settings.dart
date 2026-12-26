import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../quality_words.dart';
import '../../scope.dart';
import 'device_formats.dart';
import 'language_row.dart';
import 'settings_page.dart';

/// How videos are played: what the server may do to them, and what happens around them.
class PlaybackSettings extends StatelessWidget {
  const PlaybackSettings({super.key});

  /// What the official apps offer.
  static const _skipLengths = [5, 10, 15, 20, 25, 30];

  @override
  Widget build(BuildContext context) {
    final Session(:profile, preferences: person) = SessionScope.of(context);
    return LanguageNames(
      settings: [profile.audioLanguage, ...person.otherAudioLanguages],
      builder: (context, names) => SettingsPage(title: t('playback'), rows: rowsIn(context, names)),
    );
  }

  static bool _canConvert(Profile profile) => profile.policy?.enableVideoPlaybackTranscoding != false;

  static List<SettingRow> rowsIn(BuildContext context, Map<String, String> names) {
    final Services(:platform, preferences: device) = ServicesScope.of(context);
    final Session(:profile, preferences: person) = SessionScope.of(context);
    return [
      if (_canConvert(profile)) ...[
        // Only what can be on mobile data has a Wi-Fi that is worth a word.
        if (platform.network == null) ...[
          qualityRow(device.quality, label: t('quality_home')),
          qualityRow(device.qualityAway, label: t('quality_away')),
        ] else ...[
          qualityRow(device.quality, label: t('quality_home_wifi')),
          qualityRow(device.qualityAway, label: t('quality_away_wifi')),
          qualityRow(device.qualityCostly, label: t('quality_costly'), mostByItself: mostCostlyBitrate),
        ],
        SettingRow(label: t('converting'), icon: AppIcons.settings, onSelect: _openConverting),
      ],
      if (profile.canChange) SettingRow.flag(profile.isAutoplayOn, label: t('autoplay'), icon: AppIcons.play),
      SettingRow.flag(person.isNextOffered, label: t('offer_next'), icon: AppIcons.next),
      SettingRow.choice(
        person.stillWatching,
        label: t('ask_still_watching'),
        icon: AppIcons.visibility,
        choices: StillWatchingLimit.values,
        describe: (limit) => limit == StillWatchingLimit.never
            ? t('never')
            : t('after_time', {'time': plural('minutes', limit.duration.inMinutes)}),
      ),
      SettingRow.flag(person.isCinemaModeOn, label: t('cinema_mode'), icon: AppIcons.movie),
      SettingRow(label: t('skipping'), icon: AppIcons.schedule, onSelect: _openSkipping),
      if (profile.canChange)
        languageRow(
          profile.audioLanguage,
          names,
          label: t('audio_language'),
          others: [Option(value: originalLanguage, label: t('original_language'))],
        ),
      ?otherLanguagesRow(
        profile.audioLanguage.value,
        person.otherAudioLanguages,
        names,
        label: t('other_audio_languages'),
        explain: (language) => t('other_audio_languages_text', {'language': language}),
      ),
      if (profile.canChange) ...[
        SettingRow.flag(profile.isDefaultAudioPlayed, label: t('play_default_audio'), icon: AppIcons.audio),
        SettingRow.flag(profile.isAudioRemembered, label: t('remember_audio'), icon: AppIcons.audio),
      ],
      _skipRow(profile.skipBackSetting, label: t('skip_back')),
      _skipRow(profile.skipForwardSetting, label: t('skip_forward')),
      SettingRow.choice(
        person.resumeStepBack,
        label: t('resume_step_back'),
        icon: AppIcons.replay,
        choices: const [0, 5, 10, 30],
        describe: (seconds) => seconds == 0 ? t('off') : plural('seconds', seconds),
      ),
      if (platform.capabilities.hasScreenRates)
        SettingRow.flag(
          device.isScreenFollowing,
          label: t('screen_follows'),
          icon: AppIcons.display,
          about: t('screen_follows_about'),
        ),
      if (platform.smallWindow case final SmallWindow window)
        SettingRow.flag(
          device.isGoingSmall,
          label: t('small_window_auto'),
          icon: AppIcons.smallWindow,
          about: window.takesApp ? null : t('small_window_auto_about'),
        ),
      if (platform.screenCare case final ScreenCare care)
        SettingRow.flag(
          device.hasLevelPulls,
          label: t(care.volume == null ? 'level_pulls_light' : 'level_pulls'),
          icon: AppIcons.brightness,
        ),
      if (platform.castSearch != null)
        SettingRow.flag(
          device.usesCasts,
          label: t('casts'),
          icon: AppIcons.cast,
          about: t('casts_about', {'app': appName}),
        ),
      SettingRow(label: t('device_formats'), icon: AppIcons.display, onSelect: openDeviceFormats),
    ];
  }

  static SettingRow _skipRow(Observable<String> setting, {required String label}) => SettingRow.choice(
    setting,
    label: label,
    icon: AppIcons.schedule,
    choices: [for (final seconds in _skipLengths) '${seconds * 1000}'],
    describe: (length) => plural('seconds', (int.tryParse(length) ?? 0) ~/ 1000),
  );

  static void _openSkipping(BuildContext context) =>
      openSettings(context, title: t('skipping'), rows: skippingRowsIn(context));

  static List<SettingRow> skippingRowsIn(BuildContext context) {
    final person = SessionScope.of(context).preferences;
    return [
      for (final type in PersonPreferences.segmentTypes)
        SettingRow.choice(
          person.segmentAction(type),
          label: _describeSegment(type),
          choices: const [SegmentAction.ask, SegmentAction.skip, SegmentAction.none],
          describe: (action) => switch (action) {
            SegmentAction.ask => t('segment_ask'),
            SegmentAction.skip => t('segment_skip'),
            SegmentAction.none => t('segment_nothing'),
          },
        ),
    ];
  }

  static String _describeSegment(MediaSegmentType type) => switch (type) {
    MediaSegmentType.intro => t('segment_intro'),
    MediaSegmentType.outro => t('segment_credits'),
    MediaSegmentType.recap => t('segment_recap'),
    MediaSegmentType.preview => t('segment_preview'),
    _ => t('segment_commercial'),
  };

  static void _openConverting(BuildContext context) =>
      openSettings(context, title: t('converting'), rows: convertingRowsIn(context));

  /// None for those the server converts nothing for.
  static List<SettingRow> convertingRowsIn(BuildContext context) {
    if (!_canConvert(SessionScope.of(context).profile)) {
      return const [];
    }

    final services = ServicesScope.of(context);
    final device = services.preferences;
    final capabilities = services.platform.capabilities;
    SettingRow codecRow(Setting<String> setting, List<String> codecs, {required String label}) => SettingRow.choice(
      setting,
      label: label,
      choices: ['', ...codecs],
      describe: (codec) => codec.isEmpty ? t('automatic') : formatCodec(codec),
    );

    return [
      SettingRow.choice(
        device.maxConvertedWidth,
        label: t('max_width'),
        choices: const [null, 3840, 1920, 1280, 854, 640],
        describe: (width) => switch (width) {
          null => t('as_the_file'),
          3840 => '4K',
          final int width => '${width * 9 ~/ 16}p',
        },
      ),
      SettingRow.flag(device.isWidthForAll, label: t('max_width_for_all')),
      SettingRow.choice(
        device.maxAudioChannels,
        label: t('audio_channels'),
        choices: const [null, 1, 2, 6, 8],
        describe: (channels) => switch (channels) {
          null => t('as_the_file'),
          1 => t('mono'),
          2 => t('stereo'),
          final int channels => '${channels - 1}.1',
        },
      ),
      SettingRow.flag(device.areChannelsForAll, label: t('audio_channels_for_all')),
      codecRow(device.convertedVideoCodec, capabilities.segmentVideoCodecs, label: t('converted_video')),
      codecRow(device.convertedAudioCodec, capabilities.segmentAudioCodecs, label: t('converted_audio')),
    ];
  }
}

/// Where every byte costs something, it says what an hour takes, and how much that is at the most when the quality follows
/// the line: [mostByItself].
SettingRow qualityRow(
  Setting<Quality> setting, {
  required String label,
  List<int> steps = qualitySteps,
  int? mostByItself,
}) => SettingRow.choice(
  setting,
  label: label,
  icon: AppIcons.quality,
  choices: [Quality.best, Quality.automatic, ...steps.map(Quality.upTo)],
  describe: describeQuality,
  explain: (quality) {
    final most = quality.isAutomatic ? mostByItself : quality.most;
    return mostByItself == null || most == null
        ? null
        : t(quality.isAutomatic ? 'data_an_hour_up_to' : 'data_an_hour', {
            'size': formatSize(most * Duration.secondsPerHour ~/ 8),
          });
  },
);

/// Offers only what is less than the file itself has. Returns null when dismissed.
Future<Quality?> chooseQuality(BuildContext context, Quality current, {int? fileBitrate}) async {
  final choice = await showOptions(
    context,
    title: t('quality'),
    selected: current,
    options: [
      for (final quality in [
        Quality.best,
        Quality.automatic,
        ...listQualities(chosen: current.most, fileBitrate: fileBitrate).map(Quality.upTo),
      ])
        Option(value: quality, label: describeQuality(quality)),
    ],
  );
  return choice?.value;
}

String describeQuality(Quality quality) => switch (quality.most) {
  _ when quality.custom != null => describeCustom(quality.custom!),
  _ when quality.isAutomatic => t('quality_automatic'),
  final int most => t('quality_up_to', {'rate': formatBitrate(most)}),
  null => t('best_quality'),
};
