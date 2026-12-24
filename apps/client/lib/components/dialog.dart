import 'dart:async';

import 'package:flutter/widgets.dart';

import '../i18n.dart';
import '../theme.dart';
import 'question.dart';
import 'room.dart';
import 'spinner.dart';

/// Asks before doing something. Leaving with Back counts as no.
Future<bool> confirm(
  BuildContext context, {
  required String question,
  required String yes,
  String? detail,
  bool isGrave = false,
}) async {
  final answers = [(yes, true), (t('cancel'), false)];
  // The remote starts on the first one, so what cannot be undone comes second.
  final ordered = isGrave ? [...answers.reversed] : answers;
  return await askQuestion(context, title: question, detail: detail, answers: ordered) ?? false;
}

/// Says something that is worth reading before going on.
Future<void> tell(BuildContext context, {required String title, String? detail}) =>
    askQuestion<void>(context, title: title, detail: detail, answers: [(t('ok'), null)]);

/// Holds the screen until the server has answered, so that nothing is pressed twice.
/// Give it a [text] when that can take long, and [onBack] when someone may not want to wait for it: Back then ends
/// the wait with what that returns.
Future<T> holdWhile<T>(BuildContext context, Future<T> work, {String? text, T Function()? onBack}) async {
  final navigator = Navigator.of(context);
  final route = PageRouteBuilder<void>(
    opaque: false,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (context, _, _) => PopScope(
      canPop: onBack != null,
      child: ColoredBox(
        color: text == null ? Palette.clear : Palette.scrim,
        child: Center(
          child: Padding(
            padding: Room.marginsOf(context),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 26,
              children: [
                const Spinner(),
                if (text != null) Text(text, style: TextStyles.heading, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  final end = navigator.push(route);
  try {
    return await (onBack == null ? work : Future.any([work, end.then((_) => onBack())]));
  } finally {
    // The screens may have started over for someone else meanwhile.
    if (navigator.mounted && route.isActive) {
      navigator.removeRoute(route);
    }
  }
}
