import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/setting_list.dart';
import '../../theme.dart';

/// Opens a page of settings about one subject.
void openSettings(BuildContext context, {required String title, required List<SettingRow> rows}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(SettingsPage(title: title, rows: rows))));

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, required this.rows});

  static const width = 680.0;

  final String title;
  final List<SettingRow> rows;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Center(
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 60),
            Text(title, style: TextStyles.title),
            const SizedBox(height: 24),
            Expanded(child: SettingList(rows: rows)),
          ],
        ),
      ),
    ),
  );
}
