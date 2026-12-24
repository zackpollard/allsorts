/// How long everything takes. Tests hurry.
class Pace {
  const Pace({
    this.rest = const Duration(seconds: 20),
    this.away = const Duration(minutes: 30),
    this.watch = const Duration(seconds: 15),
    this.settle = const Duration(seconds: 1),
    this.again = const Duration(seconds: 2),
    this.moving = const Duration(seconds: 45),
    this.step = const Duration(minutes: 5),
  });

  /// Between two films.
  final Duration rest;

  /// How long a film is left alone.
  final Duration away;

  /// How long a film is looked at.
  final Duration watch;

  /// After a stop, before the next film. Without it the page may lay its idle screen over that one.
  final Duration settle;

  /// Until the page is told the same once more.
  final Duration again;

  /// Until a film has to move. The server may have to convert it first.
  final Duration moving;

  /// No step should ever take this long, as everything in it has a limit of its own.
  final Duration step;
}
