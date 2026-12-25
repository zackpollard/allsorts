import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/desk_field.dart';
import '../../components/keyboard_room.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../components/setting_list.dart';
import '../../components/step_page.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../downloads/download_settings.dart';
import '../music/music_settings.dart';
import '../web_pages.dart';
import 'about_page.dart';
import 'display_page.dart';
import 'home_settings.dart';
import 'language_row.dart';
import 'playback_settings.dart';
import 'profile_page.dart';
import 'requests_page.dart';
import 'screensaver_page.dart';
import 'server_page.dart';
import 'settings_page.dart';
import 'subtitle_settings.dart';

/// What leads to a page of settings, and what the search finds there: the settings themselves, as on their page. Languages
/// have the names given to it.
typedef _Subject = ({
  SettingRow page,
  List<SettingRow> Function(BuildContext context, Map<String, String> names)? rows,
});

/// The settings, as pages about one subject each. In a hand there is a field to search all of them.
class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final _typed = TextEditingController();
  final _field = FocusNode();

  @override
  void dispose() {
    _typed.dispose();
    _field.dispose();
    super.dispose();
  }

  /// Whoever adds a page puts it where people would look: the person, what they see, what they play, then the TV and the
  /// server.
  List<_Subject> _listSubjects() {
    final services = ServicesScope.of(context);
    final session = SessionScope.of(context);
    return [
      (
        page: _pageRow('profile', AppIcons.person, const ProfilePage()),
        rows: (context, _) => ProfilePage.rowsIn(context),
      ),
      (
        page: SettingRow(
          label: t('display'),
          detail: () => t('display_detail'),
          icon: AppIcons.display,
          onSelect: openDisplaySettings,
        ),
        rows: (context, _) => displayRows(context),
      ),
      (page: _pageRow('home', AppIcons.home, const HomeSettings()), rows: (context, _) => HomeSettings.rowsIn(context)),
      (page: _pageRow('playback', AppIcons.play, const PlaybackSettings()), rows: PlaybackSettings.rowsIn),
      (page: _pageRow('subtitles', AppIcons.subtitles, const SubtitleSettings()), rows: SubtitleSettings.rowsIn),
      (
        page: SettingRow(
          label: t('music'),
          detail: () => t('music_detail'),
          icon: AppIcons.music,
          onSelect: openMusicSettings,
        ),
        rows: (context, _) => musicRows(context),
      ),
      if (session.here != null)
        (
          page: SettingRow(
            label: t('downloads'),
            detail: () => t('downloads_detail'),
            icon: AppIcons.download,
            onSelect: openDownloadSettings,
          ),
          rows: (context, _) => downloadRows(context),
        ),
      if (services.platform.needsScreensaver || services.platform.fullScreen != null)
        (
          page: _pageRow('screensaver', AppIcons.screensaver, const ScreensaverPage()),
          rows: (context, _) => ScreensaverPage.rowsIn(context),
        ),
      (page: _requestsRow(session), rows: null),
      (
        page: SettingRow(
          label: t('server'),
          detail: () => session.account.serverName,
          icon: AppIcons.server,
          onSelect: _opens(const ServerPage()),
        ),
        // They only make sense beside what the server says of itself.
        rows: (_, _) => [
          for (final (key, icon) in [
            ('speed', AppIcons.speed),
            ('server_address', AppIcons.server),
            ('address_add', AppIcons.add),
          ])
            SettingRow(label: t(key), icon: icon, onSelect: _opens(const ServerPage())),
          ?keeperRow(context),
        ],
      ),
      (
        page: SettingRow(
          label: '${t('about')} $appName',
          detail: () => describeVersion(services),
          setting: services.versions?.state,
          icon: AppIcons.star,
          onSelect: _opens(const AboutPage()),
        ),
        rows: (context, _) => AboutPage.rowsIn(context),
      ),
    ];
  }

  static SettingRow _pageRow(String key, IconData icon, Widget page) =>
      SettingRow(label: t(key), detail: () => t('${key}_detail'), icon: icon, onSelect: _opens(page));

  static void Function(BuildContext context) _opens(Widget page) =>
      (context) => Navigator.of(context).push(screenRoute<void>(page));

  static SettingRow _requestsRow(Session session) {
    final state = session.seerr.state;
    return SettingRow(
      label: t('requests'),
      detail: () => switch (state.value) {
        SeerrState.off => t('requests_detail'),
        SeerrState.ageLimited => t('requests_age_limit'),
        SeerrState.signedOut => t('sign_in_again'),
        SeerrState.on => t('on_as', {'name': session.profile.user.value?.name ?? session.account.userName}),
      },
      icon: AppIcons.requests,
      setting: state,
      onSelect: openRequestsPage,
    );
  }

  /// Those whose own name has the words that were typed come first, pages before settings. After them come all of a page
  /// whose name has them.
  List<SettingRow> _find(BuildContext context, Map<String, String> names) {
    final subjects = _listSubjects();
    final settings = [
      for (final (:page, :rows) in subjects)
        if (rows != null) (page: page.label, rows: rows(context, names)),
      (page: t('skipping'), rows: PlaybackSettings.skippingRowsIn(context)),
      (page: t('converting'), rows: PlaybackSettings.convertingRowsIn(context)),
    ];
    bool isWanted(Iterable<String> texts) => hasWords(texts, _typed.text);
    return [
      for (final (:page, rows: _) in subjects)
        if (isWanted([page.label])) page,
      for (final (:page, :rows) in settings)
        for (final row in rows)
          if (isWanted([row.label])) row.named(page),
      for (final (:page, :rows) in settings)
        for (final row in rows)
          if (!isWanted([row.label]) && isWanted([page, row.label])) row.named(page),
    ];
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when widget.focusNode.hasFocus:
        _field.requestFocus();
      case RemoteKey.down when _field.hasFocus:
        widget.focusNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  /// Whoever looks through what was found has typed enough.
  bool _onScroll(ScrollStartNotification scroll) {
    if (scroll.dragDetails != null && Hands.areFingers(context)) {
      _field.unfocus();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => StepPage.suits(context)
      ? AboveKeyboard(child: Builder(builder: _buildWithField))
      : _buildFrame(
          context,
          top: Room.of(context).topBar,
          child: SettingList(focusNode: widget.focusNode, rows: [for (final subject in _listSubjects()) subject.page]),
        );

  Widget _buildFrame(BuildContext context, {required double top, double inset = 0, required Widget child}) => Container(
    alignment: Alignment.topCenter,
    padding: Room.marginsOf(context, inset: inset).copyWith(top: top),
    child: SizedBox(width: SettingsPage.width, child: child),
  );

  Widget _buildWithField(BuildContext context) {
    final Services(:preferences, :versions) = ServicesScope.of(context);
    final Session(:profile, preferences: person) = SessionScope.of(context);
    return RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: NotificationListener<ScrollStartNotification>(
        onNotification: _onScroll,
        child: _buildFrame(
          context,
          top: Room.of(context).headTop,
          inset: Room.of(context).isTight ? OptionRow.inset : 0,
          child: LanguageNames(
            isShown: _typed.text.isNotEmpty,
            settings: [
              profile.audioLanguage,
              profile.subtitleLanguage,
              ...person.otherAudioLanguages,
              ...person.otherSubtitleLanguages,
              ...ProfilePage.observedIn(context),
              preferences.screensaver,
              ?versions?.state,
            ],
            builder: (context, names) {
              final rows = _typed.text.trim().isEmpty
                  ? [for (final subject in _listSubjects()) subject.page]
                  : _find(context, names);
              return ListHead(
                head: _buildHead(isEmpty: rows.isEmpty),
                child: SettingList(focusNode: widget.focusNode, rows: rows, search: _typed.text),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHead({required bool isEmpty}) => Padding(
    padding: const EdgeInsets.fromLTRB(OptionRow.inset, 0, OptionRow.inset, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 24,
      children: [
        DeskField(
          controller: _typed,
          label: t('settings_search'),
          hint: t('settings_search'),
          focusNode: _field,
          isAutofocused: false,
          isSearch: true,
          onChanged: (_) => setState(() {}),
          onDone: _field.unfocus,
        ),
        if (isEmpty)
          Text(
            t('search_empty', {'term': _typed.text.trim()}),
            style: TextStyles.body.copyWith(color: Palette.textMuted),
          ),
      ],
    ),
  );
}
