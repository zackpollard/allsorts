import '../accounts/profile.dart';
import '../constants.dart';
import '../observable.dart';

/// Which subtitles the server turns on by itself, under its own names.
enum SubtitleChoice {
  standard('Default'),
  smart('Smart'),
  onlyForced('OnlyForced'),
  always('Always'),
  none('None');

  const SubtitleChoice(this.value);

  final String value;

  static SubtitleChoice of(String value) => values.where((mode) => mode.value == value).firstOrNull ?? standard;
}

/// The settings for watching that follow a person to every app, under the names the official apps use.
extension ViewingSettings on Profile {
  /// Whether the server lets this person change the settings below.
  bool get canChangeSettings => policy?.enableUserPreferenceAccess != false;

  Observable<bool> get isAutoplayOn => configured('EnableNextEpisodeAutoPlay', initial: true);

  /// Whether the tracks chosen for one episode also go for the next.
  Observable<bool> get isAudioRemembered => configured('RememberAudioSelections', initial: true);

  Observable<bool> get areSubtitlesRemembered => configured('RememberSubtitleSelections', initial: true);

  /// A code of three letters, or null for no preference.
  Observable<String?> get audioLanguage => configured('AudioLanguagePreference', initial: null);

  Observable<String?> get subtitleLanguage => configured('SubtitleLanguagePreference', initial: null);

  /// Whether the track the file marks as its own wins from the language.
  Observable<bool> get isDefaultAudioPlayed => configured('PlayDefaultAudioTrack', initial: true);

  Observable<String> get subtitleMode => configured('SubtitleMode', initial: SubtitleChoice.standard.value);

  /// In milliseconds, as the official apps write them.
  Observable<String> get skipForwardSetting =>
      custom('skipForwardLength', initial: '${defaultSkipForward.inMilliseconds}');

  Observable<String> get skipBackSetting => custom('skipBackLength', initial: '${defaultSkipBack.inMilliseconds}');

  Duration get skipForwardLength => _readLength(skipForwardSetting, defaultSkipForward);

  Duration get skipBackLength => _readLength(skipBackSetting, defaultSkipBack);

  static Duration _readLength(Observable<String> setting, Duration initial) {
    final length = int.tryParse(setting.value) ?? 0;
    return length > 0 ? Duration(milliseconds: length) : initial;
  }
}
