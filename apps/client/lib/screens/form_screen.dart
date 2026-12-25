import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/desk_field.dart';
import '../components/markable.dart';
import '../components/room.dart';
import '../i18n.dart';
import '../input/remote.dart';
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

/// What is wrong with what was typed.
class FormProblem {
  const FormProblem(this.text, {this.line});

  final String text;

  /// The place of the line it is about. None when it is about no line in particular.
  final int? line;
}

/// Asks for all [lines] on one page, which takes a real keyboard. Returns them in the same order, or null when left
/// with Back. The page only goes once [check] finds nothing wrong with them.
Future<List<String>?> fillIn(
  BuildContext context, {
  required String title,
  String detail = '',
  required List<FormLine> lines,
  Future<FormProblem?> Function(List<String> texts)? check,
}) => Navigator.of(
  context,
).push(screenRoute(_FormScreen(title: title, detail: detail, lines: lines, check: check), hasPerson: false));

class _FormScreen extends StatefulWidget {
  const _FormScreen({required this.title, required this.detail, required this.lines, required this.check});

  final String title;

  /// A word of help under the title. Empty for none.
  final String detail;
  final List<FormLine> lines;
  final Future<FormProblem?> Function(List<String> texts)? check;

  @override
  State<_FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<_FormScreen> {
  static const _width = 620.0;

  late final _texts = [for (final line in widget.lines) TextEditingController(text: line.initial)];
  late final _nodes = [for (final _ in widget.lines) FocusNode()];

  /// The first line that is still to be typed. When there is none, the last one is the likeliest to be wrong.
  late final int _start = switch (widget.lines.indexWhere((line) => line.initial.isEmpty)) {
    -1 => widget.lines.length - 1,
    final index => index,
  };

  FormProblem? _problem;

  @override
  void initState() {
    super.initState();
    _mark(_start);
  }

  /// What is typed next takes the place of what is there.
  void _mark(int line) => _texts[line].selection = TextSelection(baseOffset: 0, extentOffset: _texts[line].text.length);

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

  Future<void> _finish() async {
    final texts = [for (final text in _texts) text.text];
    final check = widget.check;
    final problem = check == null ? null : await check(texts);
    if (!mounted) {
      return;
    }

    if (problem == null) {
      return Navigator.of(context).pop(texts);
    }

    setState(() => _problem = problem);
    if (problem.line case final line?) {
      _nodes[line].requestFocus();
      _mark(line);
    }
  }

  void _forgetProblem() {
    if (_problem != null) {
      setState(() => _problem = null);
    }
  }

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
    child: RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: WholeColumn(
        child: SizedBox(
          width: _width,
          child: AutofillGroup(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.title, style: TextStyles.title),
                if (widget.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Markable(
                      child: Text(widget.detail, style: TextStyles.body.copyWith(color: Palette.textMuted)),
                    ),
                  ),
                for (final (index, line) in widget.lines.indexed) ..._line(index, line),
                const SizedBox(height: 26),
                Row(
                  spacing: 18,
                  children: [
                    ButtonRow(
                      actions: [RowAction(label: t('done'), onSelect: _finish)],
                    ),
                    if (_problem case FormProblem(line: null, :final text)) Expanded(child: _ProblemText(text)),
                  ],
                ),
              ],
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
        child: Row(
          spacing: 18,
          children: [
            ExcludeSemantics(child: Text(line.label, style: TextStyles.small)),
            if (_problem case final problem? when problem.line == index)
              Expanded(child: _ProblemText(problem.text, align: TextAlign.end)),
          ],
        ),
      ),
    DeskField(
      controller: _texts[index],
      label: line.label,
      hint: line.hint,
      focusNode: _nodes[index],
      isAutofocused: index == _start,
      isSecret: line.isSecret,
      autofillHints: line.autofillHints,
      onChanged: (_) => _forgetProblem(),
      onDone: () => _goOn(index),
    ),
  ];
}

class _ProblemText extends StatelessWidget {
  const _ProblemText(this.text, {this.align});

  final String text;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Markable(
      child: Text(
        text,
        textAlign: align,
        style: TextStyles.small.copyWith(color: Palette.accent),
      ),
    ),
  );
}
