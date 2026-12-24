import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../scope.dart';

/// Leaves what is in front, as the Back key of a remote does: this is the message a TV sends for it.
void goBack() => ServicesBinding.instance.channelBuffers.push(
  SystemChannels.navigation.name,
  SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('popRoute')),
  (_) {},
);

/// Leaves everything that is in front of the first page, and goes to its start. A page that keeps Back for itself, because
/// something on it was begun, is asked as with [goBack].
void goHome(BuildContext context) {
  final navigator = Navigator.of(context);
  final places = SessionScope.maybeOf(context)?.places;
  var isKept = false;
  navigator.popUntil((route) {
    isKept = !route.isFirst && route.popDisposition == RoutePopDisposition.doNotPop;
    return route.isFirst || isKept;
  });
  isKept ? goBack() : places?.add(Place.home);
}
