/// How long everything takes. Tests hurry.
class Pace {
  const Pace({
    this.rest = const Duration(seconds: 20),
    this.away = const Duration(minutes: 30),
    this.watch = const Duration(seconds: 15),
    this.settle = const Duration(seconds: 1),
    this.moving = const Duration(seconds: 45),
    this.step = const Duration(minutes: 5),
    this.converting = const Duration(seconds: 150),
    this.second = const Duration(seconds: 1),
  });

  /// Between two films.
  final Duration rest;

  /// How long a film is left alone.
  final Duration away;

  /// How long a film is looked at.
  final Duration watch;

  /// After whatever the server hears of from the page.
  final Duration settle;

  /// Until a film has to move. The server may have to convert it first.
  final Duration moving;

  /// Until a film has to move that the server has to convert.
  final Duration converting;

  /// What the later steps count in, which wait for things that nobody tells.
  final Duration second;

  /// No step should ever take this long, as everything in it has a limit of its own.
  final Duration step;
}
