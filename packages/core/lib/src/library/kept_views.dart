import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';

/// The libraries a person had last time, so that the first screen has its tabs before the server has answered.
class KeptViews {
  KeptViews({required KeyValueStore store, required String accountId, required bool Function() isKnown})
    : _store = store,
      _key = '$accountId/libraries',
      _isKnown = isKnown;

  /// What a tab needs. The server tells more, such as how many titles are left to watch, but that changes every day.
  static const _fields = ['Id', 'Name', 'Type', 'CollectionType'];

  /// What its picture is asked for with. It is still on the device when the server is out of reach.
  static const _tags = ['ImageTags', 'BackdropImageTags'];

  final KeyValueStore _store;
  final String _key;

  /// Whether the person is still on this device. If not, nothing of theirs may come back to it.
  final bool Function() _isKnown;

  /// Null when nothing is known, or what is there makes no sense.
  List<BaseItemDto>? read() {
    final views = switch (_store.read(_key)) {
      final String text => _decode(text),
      null => null,
    };
    return views is List<Object?> && views.every(_isView)
        ? [for (final view in views) BaseItemDto(view! as Map<String, Object?>)]
        : null;
  }

  Future<void> write(List<BaseItemDto> views) async {
    final text = jsonEncode([
      for (final view in views)
        {
          for (final field in [..._fields, ..._tags]) field: ?view.json[field],
        },
    ]);
    if (_isKnown() && text != _store.read(_key)) {
      await _store.write(_key, text);
    }
  }

  static bool _isView(Object? view) =>
      view is Map<String, Object?> &&
      view['Id'] is String &&
      _fields.every((field) => view[field] is String?) &&
      view['ImageTags'] is Map<String, Object?>? &&
      view['BackdropImageTags'] is List<Object?>?;

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}
