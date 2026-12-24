import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/markable.dart';
import '../../components/setting_list.dart';
import '../../theme.dart';

/// Opens a page of settings about one subject.
void openSettings(BuildContext context, {required String title, required List<SettingRow> rows, String? text}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(SettingsPage(title: title, rows: rows, text: text))));

/// A page of settings, or of anything else that is set from a list.
class SettingsPage extends StatelessWidget {
  SettingsPage({
    super.key,
    required this.title,
    required List<SettingRow> rows,
    this.detail,
    this.picture,
    this.text,
    this.aside,
  }) : child = SettingList(rows: rows);

  const SettingsPage.of({super.key, required this.title, required this.child, this.text})
    : detail = null,
      picture = null,
      aside = null;

  static const width = 680.0;

  final String title;
  final String? detail;

  /// Stands before the title.
  final Widget? picture;

  /// Something to read above the settings.
  final String? text;

  /// Stands beside the [text].
  final Widget? aside;
  final Widget child;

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
                  child: Markable(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MarkableLine(
                          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.title),
                        ),
                        if (detail case final String detail)
                          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyles.small),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (text case final String text)
              Padding(
                padding: const EdgeInsets.only(bottom: 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 40,
                  children: [
                    Expanded(
                      child: Markable(
                        child: Text(text, style: TextStyles.body.copyWith(color: Palette.textMuted)),
                      ),
                    ),
                    ?aside,
                  ],
                ),
              ),
            Expanded(child: child),
          ],
        ),
      ),
    ),
  );
}
