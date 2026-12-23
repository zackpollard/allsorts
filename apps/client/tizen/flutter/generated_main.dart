//
// Generated file. Do not edit.
//
// @dart = 3.8

// ignore_for_file: avoid_classes_with_only_static_members
// ignore_for_file: avoid_dynamic_calls
// ignore_for_file: avoid_private_typedef_functions
// ignore_for_file: depend_on_referenced_packages
// ignore_for_file: directives_ordering
// ignore_for_file: lines_longer_than_80_chars
// ignore_for_file: unnecessary_cast
// ignore_for_file: unused_import

import 'package:client/main_tizen.dart' as entrypoint;
import 'package:flutter/src/dart_plugin_registrant.dart';

@pragma('vm:entry-point')
class _PluginRegistrant {
  @pragma('vm:entry-point')
  static void register() {}
}

typedef _BinaryFunction = dynamic Function(List<String> args, Never message);
typedef _UnaryFunction = dynamic Function(List<String> args);
typedef _NullaryFunction = dynamic Function();

const Object _noMessage = Object();

@pragma('vm:entry-point')
void main(List<String> args, [Object? message = _noMessage]) {
  if (!identical(message, _noMessage) && entrypoint.main is _BinaryFunction) {
    (entrypoint.main as dynamic)(args, message);
  } else if (entrypoint.main is _UnaryFunction) {
    (entrypoint.main as _UnaryFunction)(args);
  } else {
    (entrypoint.main as _NullaryFunction)();
  }
}
