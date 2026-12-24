import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Holds [text], as copied in another program. Comes before the app, because a field asks for it as soon as it is
/// there. Returns what is on the clipboard now.
String? Function() putOnClipboard(WidgetTester tester, [String? text]) {
  var copied = text;
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.setData':
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        case 'Clipboard.getData':
          return {'text': copied};
        case 'Clipboard.hasStrings':
          return {'value': copied != null};
      }
      return null;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return () => copied;
}
