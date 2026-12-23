import 'constants.dart';

/// Asks what someone will probably want to know in a moment. The answer goes to the first who then puts the same
/// question, and is forgotten when nobody does in time.
///
/// It is as good as one that was asked for later, as long as [Q] holds everything that it depends on.
class Beforehand<Q, A> {
  Beforehand({required DateTime Function() now}) : _now = now;

  final DateTime Function() _now;
  _Early<Q, A>? _early;

  /// Asking the same again changes nothing while the answer is still good.
  Future<A> ask(Q question, Future<A> Function() ask) {
    if (_find(question) case final _Early<Q, A> known) {
      return known.answer;
    }

    final early = _early = _Early(question, ask(), askedAt: _now());
    early.answer.then<void>(
      (_) => early.hasCome = true,
      // Whoever wants to know asks again, and hears what is wrong.
      onError: (_) => _early = _early == early ? null : _early,
    );
    return early.answer;
  }

  /// Asks only when nobody has done so before.
  Future<A> take(Q question, Future<A> Function() ask) {
    final early = _find(question);
    _early = null;
    return early?.answer ?? ask();
  }

  _Early<Q, A>? _find(Q question) {
    final early = _early;
    if (early == null || early.question != question) {
      return null;
    }

    // One that takes long may never come.
    final limit = early.hasCome ? earlyAnswerLifetime : addressDoubtDelay;
    return _now().difference(early.askedAt) < limit ? early : null;
  }
}

class _Early<Q, A> {
  _Early(this.question, this.answer, {required this.askedAt});

  final Q question;
  final Future<A> answer;
  final DateTime askedAt;
  bool hasCome = false;
}
