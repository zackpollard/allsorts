import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/room.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player/subtitle_view.dart';
import 'language_row.dart';
import 'settings_page.dart';

/// Which subtitles come on by themselves, and what they look like, with an example beside it.
class SubtitleSettings extends StatefulWidget {
  const SubtitleSettings({super.key});

  static List<SettingRow> rowsIn(BuildContext context, Map<String, String> names) {
    final Services(:platform, preferences: device) = ServicesScope.of(context);
    final Session(:profile, preferences: person) = SessionScope.of(context);
    return [
      if (profile.canChange) ...[
        SettingRow.choice(
          profile.subtitleMode,
          label: t('subtitle_mode'),
          icon: AppIcons.subtitles,
          choices: [for (final mode in SubtitleChoice.values) mode.value],
          describe: (mode) => _describeMode(SubtitleChoice.of(mode)),
        ),
        languageRow(profile.subtitleLanguage, names, label: t('subtitle_language')),
      ],
      ?otherLanguagesRow(
        profile.subtitleLanguage.value,
        person.otherSubtitleLanguages,
        names,
        label: t('other_subtitle_languages'),
        explain: (language) => t('other_subtitle_languages_text', {'language': language}),
      ),
      if (profile.canChange)
        SettingRow.flag(profile.areSubtitlesRemembered, label: t('remember_subtitles'), icon: AppIcons.replay),
      styledLookRow(person),
      ...subtitleLookRows(person, platform),
      if (profile.policy?.enableVideoPlaybackTranscoding != false)
        SettingRow.choice(
          device.drawnInSubtitles,
          label: t('drawn_in_subtitles'),
          icon: AppIcons.server,
          choices: DrawnInSubtitles.values,
          describe: _describeDrawnIn,
        ),
    ];
  }

  static String _describeMode(SubtitleChoice mode) => switch (mode) {
    SubtitleChoice.standard => t('subtitle_mode_default'),
    SubtitleChoice.smart => t('subtitle_mode_smart'),
    SubtitleChoice.onlyForced => t('subtitle_mode_forced'),
    SubtitleChoice.always => t('subtitle_mode_always'),
    SubtitleChoice.none => t('subtitle_mode_none'),
  };

  static String _describeDrawnIn(DrawnInSubtitles choice) => switch (choice) {
    DrawnInSubtitles.pictures => t('drawn_in_pictures'),
    DrawnInSubtitles.styled => t('drawn_in_styled'),
    DrawnInSubtitles.all => t('drawn_in_all'),
  };

  @override
  State<SubtitleSettings> createState() => _SubtitleSettingsState();
}

class _SubtitleSettingsState extends State<SubtitleSettings> {
  static const _listWidth = 560.0;

  /// The list stays as it is when the page takes the other form.
  final _list = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final Session(:profile, preferences: person) = SessionScope.of(context);
    final sample = _Example(preferences: person);
    final list = LanguageNames(
      key: _list,
      settings: [profile.subtitleLanguage, ...person.otherSubtitleLanguages],
      builder: (context, names) => SettingList(rows: SubtitleSettings.rowsIn(context, names)),
    );
    return Room.of(context).isAmple
        ? _buildBeside(context, sample: sample, list: list)
        : SettingsPage.of(title: t('subtitles'), sample: sample, child: list);
  }

  static Widget _buildBeside(BuildContext context, {required Widget sample, required Widget list}) => ColoredBox(
    color: Palette.background,
    child: Padding(
      padding: Room.marginsOf(context).copyWith(top: 60),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 40,
        children: [
          Expanded(
            child: Padding(padding: const EdgeInsets.only(top: 62), child: sample),
          ),
          SizedBox(
            width: _listWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(t('subtitles'), style: TextStyles.title),
                ),
                const SizedBox(height: 24),
                Expanded(child: list),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Whether subtitles that bring a look of their own keep it.
SettingRow styledLookRow(PersonPreferences person) => SettingRow.choice(
  person.subtitleLook,
  label: t('styled_subtitles'),
  icon: AppIcons.look,
  choices: SubtitleLook.values,
  describe: (look) => switch (look) {
    SubtitleLook.asMade => t('styled_as_made'),
    SubtitleLook.own => t('styled_own_look'),
  },
);

/// How subtitles look, for the page of settings as well as during a video. Those with a look of their own can only be
/// made darker.
List<SettingRow> subtitleLookRows(PersonPreferences person, ClientPlatform platform, {bool haveOwnLook = false}) => [
  if (!haveOwnLook) ..._ownLookRows(person),
  // See `HdrShade`.
  if (!platform.isNear && platform.capabilities.hdr.isNotEmpty)
    SettingRow.choice(
      person.hdrBrightness,
      label: t('hdr_brightness'),
      icon: AppIcons.brightness,
      choices: const [100, 80, 60, 45, 30],
      describe: (brightness) => '$brightness %',
    ),
];

List<SettingRow> _ownLookRows(PersonPreferences person) => [
  SettingRow.choice(
    person.subtitleSize,
    label: t('subtitle_size'),
    icon: AppIcons.zoomIn,
    choices: const [60, 80, 100, 120, 140, 170, 200],
    describe: (size) => '$size %',
  ),
  SettingRow.choice(
    person.subtitleColor,
    label: t('subtitle_color'),
    icon: AppIcons.edit,
    choices: SubtitleColor.values,
    describe: (color) => switch (color) {
      SubtitleColor.original => t('color_original'),
      SubtitleColor.white => t('color_white'),
      SubtitleColor.grey => t('color_grey'),
      SubtitleColor.yellow => t('color_yellow'),
      SubtitleColor.green => t('color_green'),
      SubtitleColor.cyan => t('color_cyan'),
    },
  ),
  SettingRow.choice(
    person.subtitleBackground,
    label: t('subtitle_background'),
    icon: AppIcons.photo,
    choices: SubtitleBackground.values,
    describe: (background) => switch (background) {
      SubtitleBackground.none => t('background_none'),
      SubtitleBackground.shaded => t('background_shaded'),
      SubtitleBackground.solid => t('background_solid'),
    },
  ),
  SettingRow.choice(
    person.subtitleEdge,
    label: t('subtitle_edge'),
    icon: AppIcons.filter,
    choices: SubtitleEdge.values,
    describe: (edge) => switch (edge) {
      SubtitleEdge.shadow => t('edge_shadow'),
      SubtitleEdge.outline => t('edge_outline'),
      SubtitleEdge.raised => t('edge_raised'),
      SubtitleEdge.depressed => t('edge_depressed'),
      SubtitleEdge.none => t('edge_none'),
    },
  ),
  SettingRow.flag(person.isSubtitleBold, label: t('subtitle_bold'), icon: AppIcons.edit),
  SettingRow.choice(
    person.subtitleHeight,
    label: t('subtitle_position'),
    icon: AppIcons.sort,
    choices: const [0, 5, 10, 15, 20, 30, 50, 100],
    describe: (height) => switch (height) {
      0 => t('position_bottom'),
      50 => t('position_middle'),
      100 => t('position_top'),
      _ => t('position_higher', {'percent': height}),
    },
  ),
];

/// A small screen with a line of subtitles, just as they will be on the large one. A phone lies on its side for a video.
class _Example extends StatelessWidget {
  const _Example({required this.preferences});

  final PersonPreferences preferences;

  @override
  Widget build(BuildContext context) {
    final isInHand = Hands.canTouch(context);
    final page = MediaQuery.sizeOf(context);
    final screen = isInHand && page.width < page.height ? page.flipped : page;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Sizes.radius),
      child: AspectRatio(
        aspectRatio: screen.aspectRatio,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF6D8FA8), Color(0xFFC9A27A), Color(0xFF4A3B34)],
              stops: [0, 0.6, 1],
            ),
          ),
          child: FittedBox(
            child: SizedBox.fromSize(
              size: screen,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: screen),
                child: SubtitleView(
                  text: SubtitleText(main: SubtitleWords.read(t('subtitle_example'))),
                  preferences: preferences,
                  isSmallerWithPicture: isInHand,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
