import 'package:client/components/digit_pad.dart';
import 'package:client/components/option_menu.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const phoneSize = Size(390, 844);
const tabletSize = Size(820, 1180);
const phoneEdges = EdgeInsets.only(top: 47, bottom: 34);

/// Opens the settings of Zed, for a finger on a [phone] of some size. Others may be signed in there as well.
Future<TestContext> openAllSettings(
  WidgetTester tester, {
  Size? phone = phoneSize,
  Size? window,
  String? pin,
  bool hasOthers = false,
  bool canChange = true,
  double textScale = 1,
}) async {
  final ctx = TestContext(tester, {
    'GET /Users/Me': {
      'Id': 'u1',
      'Name': 'Zed',
      'Policy': {'EnableUserPreferenceAccess': canChange},
      'Configuration': const <String, Object?>{},
    },
    'POST /Users/Configuration': 204,
    'GET /Localization/Cultures': [
      {'Name': 'Danish', 'DisplayName': 'Danish', 'ThreeLetterISOLanguageName': 'dan'},
    ],
  });
  await ctx.start(phone: phone, window: window, edges: phoneEdges, textScale: textScale);
  final accounts = ctx.services.accounts;
  if (hasOthers) {
    await accounts.signIn(
      const Account(serverId: 's1', serverName: 'Server', userId: 'u2', userName: 'Amy', token: 'other'),
      address: Uri.parse('http://server'),
    );
    await accounts.activate(accounts.all.value.firstWhere((account) => account.userId == 'u1'));
    await ctx.settle();
  }
  if (pin != null) {
    await accounts.update(ctx.session.account, (known) => known.copyWith(pin: () => pin));
  }
  ctx.session.places.add(Place.settings);
  await ctx.settle();
  if (phone != null) {
    ctx.services.hands!.useFinger();
    await ctx.settle();
  }
  return ctx;
}

/// What someone does on these pages, and what they see.
extension SettingsInHand on TestContext {
  Finder rowOf(String label) =>
      find.byWidgetPredicate((widget) => widget is OptionRow && widget.option.label == label).hitTestable();

  /// The names in the list in front, from the top.
  List<String> get rows =>
      tester.widgetList<OptionRow>(find.byType(OptionRow).hitTestable()).map((row) => row.option.label).toList();

  String? detailOf(String label) => tester.widget<OptionRow>(rowOf(label)).option.detail;

  /// As it is on the device now.
  Account get person => services.accounts.find(session.account.id)!;

  Future<void> tapRow(String label) async {
    await fingers.tap(tester.getCenter(rowOf(label)));
    await settle();
  }

  Future<void> tapDigits(String digits) async {
    for (final digit in digits.split('')) {
      final key = find.descendant(of: find.byType(DigitPad), matching: find.text(digit)).hitTestable();
      await fingers.tap(tester.getCenter(key));
    }
    await settle();
  }
}
