import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/load_view.dart';
import '../components/notice.dart';
import '../i18n.dart';
import '../scope.dart';

/// Does something the server may refuse or never hear of, and says so in passing. With [done], also says
/// when it worked. Returns whether it did.
Future<bool> attempt(BuildContext context, Future<void> Function() change, {String? done}) async {
  final logger = ServicesScope.of(context).logger;
  // The page that asked may be gone by the time there is an answer.
  final navigator = Navigator.of(context);
  void say(String text) {
    if (navigator.mounted) {
      showNotice(navigator.context, text);
    }
  }

  try {
    await change();
  } on Exception catch (error, stack) {
    logger.error('The server did not do it', error, stack);
    say(_describe(error));
    return false;
  }
  if (done != null) {
    say(done);
  }
  return true;
}

String _describe(Exception error) => switch (error) {
  RequestRejected(statusCode: 401 || 403) => t('error_not_allowed'),
  _ => describeError(error),
};
