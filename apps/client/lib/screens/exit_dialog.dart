import 'package:flutter/widgets.dart';

import '../components/question.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';

/// For Back on the first screen. Does nothing where that closes no app.
Future<void> leaveApp(BuildContext context) async {
  final services = ServicesScope.of(context);
  final session = SessionScope.maybeOf(context);
  if (!services.platform.closesOnBack || services.platform.asksBeforeExit && !await _isSure(context)) {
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
