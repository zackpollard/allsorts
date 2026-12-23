/// Whether two answers say the same. A field without a value is not the same as no field.
bool isSameJson(Object? a, Object? b) => switch ((a, b)) {
  (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
    a.length == b.length &&
        a.entries.every((entry) => b.containsKey(entry.key) && isSameJson(entry.value, b[entry.key])),
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length && a.indexed.every((entry) => isSameJson(entry.$2, b[entry.$1])),
  _ => a == b,
};
