import 'package:flutter/widgets.dart';

/// Only what every text and every page needs around it.
Widget newBareApp(Widget home) => WidgetsApp(
  color: const Color(0xFF000000),
  pageRouteBuilder: <T>(settings, builder) =>
      PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
  home: home,
);
