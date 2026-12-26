import 'package:flutter/widgets.dart';

/// What a page or a row is about. Screen readers go from one such place to the next, so its words are a stop of their
/// own there, and not the beginning of what is around them.
class SpokenHeading extends StatelessWidget {
  const SpokenHeading({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(container: true, header: true, child: child);
}

/// Words beside others that are no heading: a number, the time. Alone among buttons they would else be the name of all that is
/// around them.
class SpokenAside extends StatelessWidget {
  const SpokenAside({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(container: true, child: child);
}
