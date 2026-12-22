import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/setting_list.dart';
import '../../theme.dart';

/// Opens a page of settings about one subject.
void openSettings(BuildContext context, {required String title, required List<SettingRow> rows}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(SettingsPage(title: title, rows: rows))));

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, required this.rows, this.detail, this.picture, this.text});

  static const width = 680.0;

  final String title;
  final String? detail;

  /// Stands before the title.
  final Widget? picture;

  /// Something to read above the settings.
  final String? text;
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
            Row(
              spacing: 24,
              children: [
                ?picture,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.title),
                      if (detail case final String detail)
                        Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.small),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (text case final String text)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Text(text, style: TextStyles.body.copyWith(color: Palette.textMuted)),
              ),
            Expanded(child: SettingList(rows: rows)),
          ],
        ),
      ),
    ),
  );
}
