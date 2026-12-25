import 'package:flutter/widgets.dart';

import 'sheet.dart';

/// What comes and goes as a whole on a page, such as the open one of its tabs.
class WholeView extends StatelessWidget {
  const WholeView({super.key, required this.child});

  final Widget child;

  /// Where something can still be done that was asked for in [context], once the row or card there has gone. A list
  /// loads again by itself, also while a menu lies over it. This stays for as long as nobody goes elsewhere.
  static BuildContext around(BuildContext context) {
    final page = ModalRoute.of(context)?.subtreeContext;
    if (page == null || page == context) {
      return context;
    }

    var last = context;
    context.visitAncestorElements((element) {
      // What opens over a video has to know of the picture.
      if (element == page || element.widget is WholeView || element.widget is InSight) {
        return false;
      }

      last = element;
      return true;
    });
    return last;
  }

  @override
  Widget build(BuildContext context) => child;
}
