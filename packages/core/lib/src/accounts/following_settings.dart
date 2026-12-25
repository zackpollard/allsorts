import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';

/// The settings that follow a person to every TV they sign in on. Kept on this TV, which is what the app goes by, and
/// by their server under a name of our own.
///
/// Both sides know when each was changed, and the newest change wins. Before a TV has ever changed one, it takes what
/// the server has.
class FollowingSettings implements KeyValueStore {
  FollowingSettings({
    required KeyValueStore store,
    required JellyfinClient client,
    required String accountId,
    required DateTime Function() now,
    required bool Function() isKnown,
    required Logger logger,
  }) : _store = store,
       _client = client,
       _prefix = '$accountId/',
       _now = now,
       _isKnown = isKnown,
       _logger = logger;

  /// Everything else stays on the TV, such as what depends on its screen and how a list was left.
  static const followed = {
    'audio_language_2',
    'audio_language_3',
    'audio_language_4',
    'backdrops',
    'cinema_mode',
    'clock',
    'clock_shown',
    'comic_view',
    'dates',
    'display_size',
    'home_suggestions',
    'language',
    'loudness',
    'lyrics',
    'merged_next_up',
    'next_up_days',
    'offer_next',
    'page_colours',
    'photo_order',
    'pinned_rows',
    'resume_step_back',
    'rewatching',
    'segment_commercial',
    'segment_intro',
    'segment_outro',
    'segment_preview',
    'segment_recap',
    'slide_seconds',
    'still_watching',
    'subtitle_background',
    'subtitle_bold',
    'subtitle_color',
    'subtitle_edge',
    'subtitle_height',
    'subtitle_language_2',
    'subtitle_language_3',
    'subtitle_language_4',
    'subtitle_look',
    'subtitle_size',
    'text_size',
    'theme_songs',
    'theme_videos',
    'third_place',
    'two_columns',
    'typeface',
  };

  static const _preferencesId = 'settings';
  static const _preferencesClient = 'everyfin';
  static const _field = 'settings';

  final KeyValueStore _store;
  final JellyfinClient _client;
  final String _prefix;
  final DateTime Function() _now;

  /// Whether the person is still on this TV. If not, nothing of theirs may come back to it.
  final bool Function() _isKnown;
  final Logger _logger;
  final _listeners = <String, List<void Function()>>{};

  /// The one that is being told about.
  String? _taking;
  bool _isWaiting = false;
  Future<void> _requests = Future.value();

  String get _changesKey => '${_prefix}changed';

  @override
  String? read(String key) => _store.read(key);

  @override
  Future<void> write(String key, String? value) async {
    final name = _nameOf(key);
    if (name == null) {
      return _store.write(key, value);
    }

    // What the other TV wrote stays as it is, even if the app there is newer and this one makes less of it.
    if (name == _taking || value == _store.read(key)) {
      return;
    }

    final changes = _changes;
    // Newer than all this TV has seen, even when its clock is wrong.
    changes[name] = max(_now().millisecondsSinceEpoch, (changes[name] ?? 0) + 1);
    await Future.wait([_store.write(key, value), _writeChanges(changes)]);
    unawaited(sync());
  }

  @override
  Future<void> removeAll(String prefix) => _store.removeAll(prefix);

  @override
  Future<void> flush() => _store.flush();

  /// Calls [onChange] when the setting behind [key] was changed on another TV.
  void listen(String key, void Function() onChange) {
    if (_nameOf(key) case final name?) {
      (_listeners[name] ??= []).add(onChange);
    }
  }

  /// Brings this TV and the server to the same settings. A server that has no part in it is no error, and is asked
  /// again next time.
  Future<void> sync() {
    if (_isWaiting) {
      return _requests;
    }

    _isWaiting = true;
    return _requests = _requests.then((_) async {
      _isWaiting = false;
      try {
        await _sync();
      } on Exception catch (error) {
        _logger.debug('The server did not keep the settings: $error');
      }
    });
  }

  Future<void> _sync() async {
    final preferences = await _client.displayPreference.getDisplayPreferences(
      displayPreferencesId: _preferencesId,
      client: _preferencesClient,
    );
    if (!_isKnown()) {
      return;
    }

    final kept = _decode(preferences.customPrefs?[_field]);
    final newer = _exchange(kept);
    if (newer.isEmpty) {
      return;
    }

    await _client.displayPreference.updateDisplayPreferences(
      displayPreferencesId: _preferencesId,
      client: _preferencesClient,
      body: DisplayPreferencesDto({
        ...preferences.json,
        'CustomPrefs': {
          ...?preferences.customPrefs,
          _field: jsonEncode({...kept, ...newer}),
        },
      }),
    );
  }

  /// Takes what was changed elsewhere since, and returns what was changed here.
  Map<String, Object?> _exchange(Map<String, Object?> kept) {
    final changes = _changes;
    final taken = <String, String?>{};
    final newer = <String, Object?>{};
    for (final name in followed) {
      final value = _store.read('$_prefix$name');
      final changed = changes[name] ?? 0;
      if (kept[name] case [final String? theirs, final int theirChange] when theirChange >= changed) {
        if (theirs != value) {
          taken[name] = theirs;
        }
        if (theirChange > changed) {
          changes[name] = theirChange;
        }
      } else if (value != null || changed > 0) {
        newer[name] = [value, changed];
      }
    }
    _take(taken, changes);
    return newer;
  }

  void _take(Map<String, String?> taken, Map<String, int> changes) {
    for (final MapEntry(:key, :value) in taken.entries) {
      unawaited(_store.write('$_prefix$key', value));
    }
    unawaited(_writeChanges(changes));

    for (final name in taken.keys) {
      _taking = name;
      for (final onChange in _listeners[name] ?? const <void Function()>[]) {
        onChange();
      }
    }
    _taking = null;
  }

  /// When each was changed last, in milliseconds since 1970.
  Map<String, int> get _changes => {
    for (final MapEntry(:key, :value) in _decode(_store.read(_changesKey)).entries)
      if (value is int) key: value,
  };

  Future<void> _writeChanges(Map<String, int> changes) =>
      _store.write(_changesKey, changes.isEmpty ? null : jsonEncode(changes));

  String? _nameOf(String key) {
    final name = key.startsWith(_prefix) ? key.substring(_prefix.length) : null;
    return followed.contains(name) ? name : null;
  }

  static Map<String, Object?> _decode(Object? text) {
    try {
      return switch (text is String ? jsonDecode(text) : null) {
        final Map<String, Object?> values => values,
        _ => {},
      };
    } on FormatException {
      return {};
    }
  }
}
