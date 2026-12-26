import 'package:flutter/widgets.dart';

/// Whether somebody has told an iPhone or a Mac to move less. [MediaQuery] says so too, but not yet in the Flutter that LG
/// has for its TVs (3.47.9).
bool wantsLessMotion(BuildContext context) => View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;
