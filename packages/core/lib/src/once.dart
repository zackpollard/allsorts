/// Asks once and keeps the answer. A failure is not worth keeping, so then the next one asks again.
class Once<T> {
  Once(this._ask);

  final Future<T> Function() _ask;
  Future<T>? _answer;

  Future<T> get() => _answer ??= _ask().onError<Exception>((error, stack) {
    _answer = null;
    Error.throwWithStackTrace(error, stack);
  });
}
