import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/load_view.dart';
import '../components/toasts.dart';
import '../i18n.dart';
import '../scope.dart';

/// Does something the server may refuse or never hear of, and says so in passing. With [done], also says
/// when it worked. Returns whether it did.
Future<bool> attempt(BuildContext context, Future<void> Function() change, {String? done}) async {
  // The page that asked may be gone by the time there is an answer.
  final services = ServicesScope.of(context);
  try {
    await change();
  } on Exception catch (error, stack) {
    services.logger.error('The server did not do it', error, stack);
    services.toasts.show(_newToast(_describe(error)));
    return false;
  }
  if (done != null) {
    services.toasts.show(_newToast(done));
  }
  return true;
}

/// Only what was done last is still news.
Toast _newToast(String text) => Toast(text, subject: 'attempt');

String _describe(Exception error) => switch (error) {
  RequestRejected(statusCode: 401 || 403) => t('error_not_allowed'),
  _ => describeError(error),
};
