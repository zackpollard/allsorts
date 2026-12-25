import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/dialog.dart';
import '../i18n.dart';
import '../scope.dart';

/// Shows a page of the web in the browser of this device. When none opens, or there are no [OtherApps] any more, the address
/// is shown, to be typed elsewhere.
Future<void> openPage(BuildContext context, Uri page) async {
  final isOpen = await ServicesScope.of(context).platform.otherApps?.open(page) ?? false;
  if (!isOpen && context.mounted) {
    await tell(context, title: t('sign_in_no_browser'), detail: '$page');
  }
}
