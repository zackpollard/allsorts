import 'package:flutter/widgets.dart';

import '../components/question.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';

/// Samsung asks TV apps to check before closing, and Back is easily pressed once too often.
Future<void> confirmExit(BuildContext context) async {
  final Services(:platform, :logger) = ServicesScope.of(context);
  final session = SessionScope.maybeOf(context);
  final isLeaving = await askQuestion(
    context,
    title: t('exit_question', {'app': appName}),
    answers: [(t('exit'), true), (t('stay'), false)],
  );
  if (!(isLeaving ?? false)) {
    return;
  }

  // The line to the server goes with the app.
  try {
    await session?.untilReported(session.player.stop());
  } on Exception catch (error, stack) {
    logger.error('Could not stop playing before closing', error, stack);
  }
  await platform.exit();
}
