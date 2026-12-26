import 'dart:async';
import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../books/reading_facts.dart';
import '../music/music_facts.dart';
import '../observable.dart';
import '../ports.dart';

extension PolicyFacts on UserPolicy {
  /// Whether some titles are kept from this person.
  bool get hasAgeLimit =>
      maxParentalRating != null || [blockedTags, allowedTags, blockUnratedItems].any((list) => list.isNotEmpty);

  /// Which libraries this person sees, to be compared. Null for someone who sees all of them.
  String? get libraryLimit => enableAllFolders ?? true ? null : jsonEncode([...enabledFolders]..sort());
}

/// What the server keeps about the person signed in: what they may do, and the
/// settings that follow them to every app.
///
/// Settings can be used before [load] is done. They hold their initial value until then.
class Profile {
  Profile({required JellyfinClient client, required Logger logger}) : _client = client, _logger = logger;

  /// The official apps keep their settings here, so we share them.
  static const _preferencesId = 'usersettings';
  static const _preferencesClient = 'emby';

  final JellyfinClient _client;
  final Logger _logger;
  final user = Observable<UserDto?>(null);
  final _configured = <String, _ServerSetting<Object?>>{};
  final _custom = <String, _ServerSetting<Object?>>{};
  final _customFlags = <String, Observable<bool>>{};
  final _listed = <String, Observable<bool>>{};
  Map<String, Object?>? _customValues;

  /// Requests go out one after another. Each change replaces everything on the server, and an answer
  /// from before a change must not come in after it.
  Future<void> _requests = Future.value();
  Future<void>? _loaded;

  UserPolicy? get policy => user.value?.policy;

  bool get isAdministrator => policy?.isAdministrator ?? false;

  /// Whether the server lets this person change their password, picture and [configured] settings.
  /// The [custom] ones are always theirs.
  bool get canChange => isAdministrator || (policy?.enableUserPreferenceAccess ?? false);

  bool get canManageCollections => isAdministrator || (policy?.enableCollectionManagement ?? false);

  /// Whether they may take titles along on their devices. As long as nobody knows, the server says it when it is asked.
  bool get canDownload => policy?.enableContentDownloading ?? true;

  /// Whether the server makes smaller copies of [item] for them. A book only comes as it is.
  bool canShrink(BaseItemDto item) =>
      !item.isBook &&
      (policy?.enablePlaybackRemuxing ?? true) &&
      ((item.isMusic ? policy?.enableAudioPlaybackTranscoding : policy?.enableVideoPlaybackTranscoding) ?? true);

  bool get canManageSubtitles => isAdministrator || (policy?.enableSubtitleManagement ?? false);

  /// Whether the server lets this person play anything. Assumed until it has said so.
  bool get canPlayMedia => policy?.enableMediaPlayback ?? true;

  /// Whether some titles are kept from this person. Null until the server has said so.
  bool? get hasAgeLimit => policy?.hasAgeLimit;

  /// Whether an episode under Continue watching and Next up has its own picture, which can give away
  /// what happens, or that of its series.
  Observable<bool> get showsEpisodePictures => customFlag('useEpisodeImagesInNextUpAndResume', initial: false);

  /// Asks the server once. Completes even when it cannot be reached.
  Future<void> load() => _loaded ?? reload();

  /// Asks again, such as after the server says this person was changed.
  Future<void> reload() => _loaded = _requests = _requests.then((_) => _load());

  /// A field of the person's configuration, such as `EnableNextEpisodeAutoPlay`.
  Observable<T> configured<T extends Object?>(String field, {required T initial}) => _setting(
    _configured,
    field,
    initial: initial,
    current: () => user.value?.configuration?.json,
    write: (value) => _writeConfiguration(field, value),
  );

  /// One of the free-form settings the official apps share, such as `homesection0`. Always text.
  Observable<String> custom(String key, {String initial = ''}) => _setting(
    _custom,
    key,
    initial: initial,
    current: () => _customValues,
    write: (value) => _writeCustom(key, value),
  );

  /// The same for a choice the official apps write as `true` or `false`.
  Observable<bool> customFlag(String key, {required bool initial}) => _customFlags.putIfAbsent(key, () {
    final text = custom(key, initial: '$initial');
    final flag = Observable(text.value == 'true');
    text.listen((value) => flag.value = value == 'true');
    flag.listen((value) => text.value = '$value');
    return flag;
  });

  /// Whether a list of IDs in the configuration, such as `LatestItemsExcludes`, has this one.
  Observable<bool> listed(String field, String id) => _listed.putIfAbsent('$field $id', () {
    final ids = configured<List<Object?>>(field, initial: const []);
    bool isThis(Object? other) => other is String && other.replaceAll('-', '') == id;
    final flag = Observable(ids.value.any(isThis));
    ids.listen((value) => flag.value = value.any(isThis));
    flag.listen((isListed) {
      if (ids.value.any(isThis) != isListed) {
        ids.value = [...ids.value.where((other) => !isThis(other)), if (isListed) id];
      }
    });
    return flag;
  });

  Observable<T> _setting<T extends Object?>(
    Map<String, _ServerSetting<Object?>> settings,
    String name, {
    required T initial,
    required Map<String, Object?>? Function() current,
    required Future<void> Function(T value) write,
  }) {
    if (settings[name] case final _ServerSetting<T> known) {
      return known;
    }

    final setting = _ServerSetting<T>(name, initial, (setting, value) => _enqueue(setting, () => write(value)))
      ..receive(current());
    settings[name] = setting;
    return setting;
  }

  /// The two halves are of use without each other.
  Future<void> _load() async {
    Future<void> receive<T>(Future<T> request, void Function(T) receive) => request
        .then(receive)
        .onError<Exception>((error, stack) => _logger.error('Could not load the profile', error, stack));

    await Future.wait([
      receive(_client.user.getCurrentUser(), _receiveUser),
      receive(_getPreferences(), _receiveCustom),
    ]);
  }

  void _receiveUser(UserDto person) {
    user.value = person;
    for (final setting in _configured.values) {
      setting.receive(person.configuration?.json);
    }
  }

  void _receiveCustom(DisplayPreferencesDto preferences) {
    _customValues = preferences.customPrefs;
    for (final setting in _custom.values) {
      setting.receive(_customValues);
    }
  }

  Future<DisplayPreferencesDto> _getPreferences() =>
      _client.displayPreference.getDisplayPreferences(displayPreferencesId: _preferencesId, client: _preferencesClient);

  /// Reads first, so that a change made in another app meanwhile is not undone.
  Future<void> _writeConfiguration(String field, Object? value) async {
    final person = await _client.user.getCurrentUser();
    final configuration = UserConfiguration({...?person.configuration?.json, field: value});
    await _client.user.updateUserConfiguration(body: configuration);
    _receiveUser(UserDto({...person.json, 'Configuration': configuration.json}));
  }

  Future<void> _writeCustom(String key, String value) async {
    final current = await _getPreferences();
    final changed = DisplayPreferencesDto({
      ...current.json,
      'CustomPrefs': {...?current.customPrefs, key: value},
    });
    await _client.displayPreference.updateDisplayPreferences(
      displayPreferencesId: _preferencesId,
      client: _preferencesClient,
      body: changed,
    );
    _receiveCustom(changed);
  }

  /// A change the server did not take is undone on screen too, by asking what it has.
  void _enqueue(_ServerSetting<Object?> setting, Future<void> Function() write) {
    setting.changesUnderway++;
    _requests = _requests.then((_) async {
      try {
        await write();
        setting.changesUnderway--;
      } on Exception catch (error, stack) {
        setting.changesUnderway--;
        _logger.error('Could not save the setting', error, stack);
        await _load();
      }
    });
  }
}

class _ServerSetting<T> extends Observable<T> {
  _ServerSetting(this._name, this._initial, void Function(_ServerSetting<T> setting, T value) write) : super(_initial) {
    listen((value) => _isReceiving ? null : write(this, value));
  }

  final String _name;
  final T _initial;
  bool _isReceiving = false;

  /// While there are any, the choice made here is newer than what the server says.
  int changesUnderway = 0;

  void receive(Map<String, Object?>? values) {
    if (changesUnderway > 0) {
      return;
    }

    _isReceiving = true;
    final received = values?[_name];
    value = received is T ? received : _initial;
    _isReceiving = false;
  }
}
