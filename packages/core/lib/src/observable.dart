/// A value that tells its listeners when it changes.
class Observable<T> {
  Observable(this._value);

  T _value;
  final _listeners = <void Function(T)>{};

  T get value => _value;

  int get listenerCount => _listeners.length;

  set value(T next) {
    if (next == _value) {
      return;
    }

    _value = next;
    for (final listener in [..._listeners]) {
      listener(next);
    }
  }

  /// Returns the function that stops listening.
  void Function() listen(void Function(T) onChange) {
    // Wrapped so that the same function can listen twice and stop once.
    void listener(T value) => onChange(value);
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
}
