import 'package:flutter/widgets.dart';

import '../components/question.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';

/// For Back on the first screen. A computer has a window for people to close, so there it does nothing.
Future<void> leaveApp(BuildContext context) async {
  final services = ServicesScope.of(context);
  final session = SessionScope.maybeOf(context);
  if (services.platform.isAtDesk || services.platform.asksBeforeExit && !await _isSure(context)) {
    return;
  }

  await services.leave(session);
  await services.platform.exit();
}

Future<bool> _isSure(BuildContext context) async =>
    await askQuestion(
      context,
      title: t('exit_question', {'app': appName}),
      answers: [(t('exit'), true), (t('stay'), false)],
    ) ??
    false;
