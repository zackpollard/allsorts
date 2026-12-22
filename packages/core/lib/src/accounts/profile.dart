import 'dart:async';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../observable.dart';
import '../ports.dart';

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
  Map<String, Object?>? _customValues;

  /// Changes go out one after another, because each replaces everything on the server.
  Future<void> _writes = Future.value();
  Future<void>? _loaded;

  UserPolicy? get policy => user.value?.policy;

  /// Asks the server once. Completes even when it cannot be reached.
  Future<void> load() => _loaded ??= _load();

  /// Asks again, such as after the server says this person was changed.
  Future<void> reload() => _loaded = _load();

  /// A field of the person's configuration, such as `EnableNextEpisodeAutoPlay`.
  Observable<T> configured<T extends Object?>(String field, {required T initial}) => _setting(
    _configured,
    field,
    initial: initial,
    current: () => user.value?.configuration?.json,
    write: (value) => _enqueue(() => _writeConfiguration(field, value)),
  );

  /// One of the free-form settings the official apps share, such as `homesection0`. Always text.
  Observable<String> custom(String key, {String initial = ''}) => _setting(
    _custom,
    key,
    initial: initial,
    current: () => _customValues,
    write: (value) => _enqueue(() => _writeCustom(key, value)),
  );

  Observable<T> _setting<T extends Object?>(
    Map<String, _ServerSetting<Object?>> settings,
    String name, {
    required T initial,
    required Map<String, Object?>? Function() current,
    required void Function(T value) write,
  }) {
    if (settings[name] case final _ServerSetting<T> known) {
      return known;
    }

    final setting = _ServerSetting<T>(name, initial, write)..receive(current());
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
  void _enqueue(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).onError<Exception>((error, stack) async {
      _logger.error('Could not save the setting', error, stack);
      await reload();
    });
  }
}

class _ServerSetting<T> extends Observable<T> {
  _ServerSetting(this._name, this._initial, void Function(T value) write) : super(_initial) {
    listen((value) => _isReceiving ? null : write(value));
  }

  final String _name;
  final T _initial;
  bool _isReceiving = false;

  void receive(Map<String, Object?>? values) {
    _isReceiving = true;
    final received = values?[_name];
    value = received is T ? received : _initial;
    _isReceiving = false;
  }
}
