/// Helpers the generated code uses to read decoded JSON.
T? readAs<S, T>(Object? value, T Function(S) wrap) => value is S ? wrap(value) : null;

T? readObject<T>(Object? value, T Function(Map<String, Object?>) wrap) =>
    value is Map<String, Object?> ? wrap(value) : null;

DateTime? readDate(Object? value) => value is String ? DateTime.tryParse(value) : null;

/// Missing and null lists read as empty, and unreadable entries are left out.
List<T> readList<T extends Object>(Object? value, T? Function(Object?) read) => [
  if (value is List)
    for (final item in value) ?read(item),
];

T requireBody<T extends Object>(T? body) => body ?? (throw const FormatException('Empty response'));
