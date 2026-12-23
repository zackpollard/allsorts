import 'package:flutter/widgets.dart';

import '../components/question.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';

/// For Back on the first screen.
Future<void> leaveApp(BuildContext context) async {
  final platform = ServicesScope.of(context).platform;
  final session = SessionScope.maybeOf(context);
  if (platform.asksBeforeExit && !await _isSure(context)) {
    return;
  }

  // The line to the server goes with the app.
  await session?.untilReported(session.player.stop());
  await platform.exit();
}

Future<bool> _isSure(BuildContext context) async =>
    await askQuestion(
      context,
      title: t('exit_question', {'app': appName}),
      answers: [(t('exit'), true), (t('stay'), false)],
    ) ??
    false;
