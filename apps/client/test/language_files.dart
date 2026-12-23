import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Danish and Arabic with only a few texts, and one text more than the app has in English. Arabic has a very long one.
final _files = {
  'en': {'apples_one': '{count} apple', 'apples_other': '{count} apples'},
  'languages': {'en': 'English', 'da': 'Dansk', 'ar': 'العربية'},
  'da': {
    'home': 'Hjem',
    'settings': 'Indstillinger',
    'decimal_separator': ',',
    'thousands_separator': '.',
    'date_day_first': '{day}. {month} {year}',
    'month_12': 'december',
    'apples_other': '{count} æbler',
    'this_device': 'Denne {device}',
    'favorites_hint': 'Hold nede',
    'favorites_hint_on_computer': 'Højreklik',
  },
  'ar': {'home': 'الرئيسية', 'settings': 'الإعدادات', 'apples_two': 'تفاحتان', 'long': 'ا' * 50000},
};

/// Call before anything is read, because what was read is kept.
void useTestLanguages() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
    message,
  ) async {
    final key = Uri.decodeFull(utf8.decode(message!.buffer.asUint8List()));
    final file = File('${Platform.environment['UNIT_TEST_ASSETS']}/$key');
    final texts = _files[key.split('/').last.replaceFirst('.json', '')];
    if (texts == null) {
      return ByteData.sublistView(file.readAsBytesSync());
    }

    final own = file.existsSync() ? jsonDecode(file.readAsStringSync()) as Map<String, Object?> : const {};
    return ByteData.sublistView(utf8.encode(jsonEncode({...own, ...texts})));
  });
}
