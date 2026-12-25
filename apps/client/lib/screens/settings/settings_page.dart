import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/markable.dart';
import '../../components/option_menu.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/setting_list.dart';
import '../../components/spoken_heading.dart';
import '../../components/whole_words.dart';
import '../../theme.dart';
import '../screen_corner.dart';

/// Opens a page of settings about one subject.
void openSettings(BuildContext context, {required String title, required List<SettingRow> rows, String? text}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(SettingsPage(title: title, rows: rows, text: text))));

/// A page of settings, or of anything else that is set from a list. On a small page all of it scrolls as one.
class SettingsPage extends StatefulWidget {
  SettingsPage({
    super.key,
    required this.title,
    required List<SettingRow> rows,
    this.detail,
    this.text,
    this.picture,
    this.aside,
  }) : child = SettingList(rows: rows),
       sample = null;

  /// With a [child] that is a list, or a [LoadView] with one. What that shows meanwhile is an [UnderListHead].
  const SettingsPage.of({super.key, required this.title, required this.child, this.text, this.sample})
    : detail = null,
      picture = null,
      aside = null;

  static const width = 680.0;

  /// For a [LoadView] in it.
  static Widget showFailure(BuildContext context, Object error, VoidCallback retry) =>
      UnderListHead(child: ErrorPanel.of(error, onRetry: retry));

  final String title;
  final String? detail;

  /// What the page is about, where the settings alone do not say it.
  final String? text;

  /// Stands before the title.
  final Widget? picture;

  /// Stands beside the text, or below it on a narrow page.
  final Widget? aside;

  /// Shows what is set here. It stays in sight while there is room for it and for the list.
  final Widget? sample;
  final Widget child;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// Of the height of the page.
  static const _mostOfSample = 0.35;

  /// The list stays as it is when the page takes another form.
  final _list = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final list = KeyedSubtree(key: _list, child: widget.child);
    return ColoredBox(
      color: Palette.background,
      child: Room.of(context).isTight
          ? _buildSmall(list)
          : PageColumn(
              width: SettingsPage.width,
              child: _buildAbove(
                list,
                above: [
                  _buildHead(top: 60, bottom: 24),
                  if (widget.sample case final Widget sample) _buildSample(sample),
                ],
              ),
            ),
    );
  }

  Widget _buildAbove(Widget list, {required List<Widget> above}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ...above,
      Expanded(child: list),
    ],
  );

  Widget _buildSample(Widget sample) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.heightOf(context) * _mostOfSample),
      child: sample,
    ),
  );

  Widget _buildSmall(Widget list) {
    final room = Room.of(context);
    final head = _buildHead(top: room.titleTop, bottom: 14);
    final sample = widget.sample;
    final page = switch (sample) {
      null => _buildAsOne(list, head: [head]),
      final sample when room.isLow => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: _besideWords(
              Padding(
                padding: EdgeInsets.only(top: room.titleTop),
                child: sample,
              ),
            ),
          ),
          Expanded(flex: 3, child: _buildAsOne(list, head: [head])),
        ],
      ),
      final sample when RoomText.isLarge(context) => _buildAsOne(list, head: [head, _buildSample(sample)]),
      final sample => _buildAbove(list, above: [_besideWords(head), _besideWords(_buildSample(sample))]),
    };
    return Padding(
      padding: Room.marginsOf(context, inset: OptionRow.inset),
      child: page,
    );
  }

  Widget _buildAsOne(Widget list, {required List<Widget> head}) => Center(
    child: SizedBox(
      width: SettingsPage.width,
      child: ListHead(
        head: _besideWords(Column(crossAxisAlignment: CrossAxisAlignment.start, children: head)),
        hasStop: false,
        child: list,
      ),
    ),
  );

  /// In one line with the words of the rows, which are lit a little further than those go.
  static Widget _besideWords(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: OptionRow.inset),
    child: child,
  );

  Widget _buildHead({required double top, required double bottom}) {
    final isTight = Room.of(context).isTight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: top),
        Row(
          spacing: isTight ? 16 : 24,
          children: [
            ?widget.picture,
            Expanded(
              child: Markable(
                child: SpokenHeading(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MarkableLine(
                        child: isTight
                            ? WholeWords(widget.title, style: TextStyles.title, maxLines: 4)
                            : Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyles.title),
                      ),
                      if (widget.detail case final String detail)
                        Text(
                          detail,
                          maxLines: isTight ? null : 2,
                          overflow: isTight ? null : TextOverflow.ellipsis,
                          style: TextStyles.small,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (isTight) const CornerSpace.besideTitle(),
          ],
        ),
        SizedBox(height: bottom),
        if (widget.text case final String text)
          Padding(
            padding: EdgeInsets.only(bottom: bottom),
            child: _buildText(text),
          ),
      ],
    );
  }

  Widget _buildText(String text) {
    final words = Markable(
      child: Text(text, style: TextStyles.body.copyWith(color: Palette.textMuted)),
    );
    return switch (widget.aside) {
      null => words,
      final aside when Room.of(context).isNarrow => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 24,
        children: [words, aside],
      ),
      final aside => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 40,
        children: [
          Expanded(child: words),
          aside,
        ],
      ),
    };
  }
}
