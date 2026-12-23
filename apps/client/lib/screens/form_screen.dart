import 'dart:math';

import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/desk_field.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../input/tab_keys.dart';
import '../theme.dart';

/// Something to type, see [fillIn].
class FormLine {
  const FormLine({
    required this.label,
    this.initial = '',
    this.hint = '',
    this.isSecret = false,
    this.autofillHints = const [],
  });

  final String label;
  final String initial;

  /// See [DeskField.hint].
  final String hint;

  /// See [DeskField.isSecret].
  final bool isSecret;

  /// See [DeskField.autofillHints].
  final List<String> autofillHints;
}

/// Asks for all [lines] on one page, which takes a real keyboard. Returns them in the same order, or null when left
/// with Back.
Future<List<String>?> fillIn(
  BuildContext context, {
  required String title,
  String detail = '',
  required List<FormLine> lines,
}) =>
    Navigator.of(context).push(screenRoute(_FormScreen(title: title, detail: detail, lines: lines), hasPerson: false));

class _FormScreen extends StatefulWidget {
  const _FormScreen({required this.title, required this.detail, required this.lines});

  final String title;

  /// A word of help under the title. Empty for none.
  final String detail;
  final List<FormLine> lines;

  @override
  State<_FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<_FormScreen> {
  static const _width = 620.0;

  late final _texts = [for (final line in widget.lines) TextEditingController(text: line.initial)];
  late final _nodes = [for (final _ in widget.lines) FocusNode()];

  /// The first line that is still to be typed.
  late final _start = max(0, widget.lines.indexWhere((line) => line.initial.isEmpty));

  @override
  void dispose() {
    for (final text in _texts) {
      text.dispose();
    }
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  /// Enter goes on to the next line, and from the last one it is done.
  void _goOn(int index) => index < _nodes.length - 1 ? _nodes[index + 1].requestFocus() : _finish();

  void _finish() => Navigator.of(context).pop([for (final text in _texts) text.text]);

  static bool _onPress(RemotePress press) {
    final direction = switch (press.key) {
      RemoteKey.up => TraversalDirection.up,
      RemoteKey.down => TraversalDirection.down,
      _ => null,
    };
    return direction != null && FocusManager.instance.primaryFocus!.focusInDirection(direction);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: TabKeys(
      child: RemoteArea(
        canFocus: false,
        onPress: _onPress,
        child: Center(
          child: SizedBox(
            width: _width,
            child: AutofillGroup(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.title, style: TextStyles.title),
                  if (widget.detail.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(widget.detail, style: TextStyles.body.copyWith(color: Palette.textMuted)),
                    ),
                  for (final (index, line) in widget.lines.indexed) ..._line(index, line),
                  const SizedBox(height: 26),
                  ButtonRow(
                    actions: [
                      RowAction(label: t('done'), onSelect: _finish),
                      RowAction(label: t('cancel'), onSelect: Navigator.of(context).pop),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _line(int index, FormLine line) => [
    const SizedBox(height: 18),
    // The title says it where there is only one.
    if (widget.lines.length > 1)
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ExcludeSemantics(child: Text(line.label, style: TextStyles.small)),
      ),
    DeskField(
      controller: _texts[index],
      label: line.label,
      hint: line.hint,
      focusNode: _nodes[index],
      isAutofocused: index == _start,
      isSecret: line.isSecret,
      autofillHints: line.autofillHints,
      onDone: () => _goOn(index),
    ),
  ];
}
