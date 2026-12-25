import 'dart:math';

import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/desk_field.dart';
import '../components/desk_text.dart';
import '../components/markable.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/spinner.dart';
import '../components/step_page.dart';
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
    this.keyboard = TextInputType.text,
    this.autofillHints = const [],
  });

  final String label;
  final String initial;

  /// See [DeskField.hint].
  final String hint;

  /// See [DeskField.isSecret].
  final bool isSecret;

  /// See [DeskField.keyboard].
  final TextInputType keyboard;

  /// See [DeskField.autofillHints].
  final List<String> autofillHints;
}

/// What is typed on a form, and where the cursor is.
class FormTexts {
  FormTexts(this.lines) {
    _mark(start);
  }

  final List<FormLine> lines;
  late final _texts = [for (final line in lines) TextEditingController(text: line.initial)];
  late final _nodes = [for (final _ in lines) FocusNode()];

  /// The first line that is still to be typed. When there is none, the last one is the likeliest to be wrong.
  late final int start = switch (lines.indexWhere((line) => line.initial.isEmpty)) {
    -1 => lines.length - 1,
    final index => index,
  };

  List<String> get values => [for (final text in _texts) text.text];

  TextEditingController textOf(int line) => _texts[line];

  FocusNode nodeOf(int line) => _nodes[line];

  /// Enter goes on to the next line, and from the last one it is done.
  void goOn(int line, {required VoidCallback onDone}) =>
      line < _nodes.length - 1 ? _nodes[line + 1].requestFocus() : onDone();

  /// What is typed next takes the place of what is in this [line].
  void retype(int line) {
    _nodes[line].requestFocus();
    _mark(line);
  }

  void _mark(int line) => _texts[line].selection = TextSelection(baseOffset: 0, extentOffset: _texts[line].text.length);

  void dispose() {
    for (final text in _texts) {
      text.dispose();
    }
    for (final node in _nodes) {
      node.dispose();
    }
  }
}

/// What is wrong with what was typed.
class FormProblem {
  const FormProblem(this.text, {this.line});

  /// Nothing is, and the form stays all the same.
  static const none = FormProblem('');

  final String text;

  /// The place of the line it is about. None when it is about no line in particular.
  final int? line;
}

/// Asks for all [lines] on one page, which takes a real keyboard. Returns them in the same order, or null when left
/// with Back. The page only goes once [check] finds nothing wrong with them. In a hand it says what its button is for,
/// which is [done].
Future<List<String>?> fillIn(
  BuildContext context, {
  required String title,
  String detail = '',
  String? done,
  required List<FormLine> lines,
  Future<FormProblem?> Function(List<String> texts)? check,
}) => Navigator.of(context).push(
  screenRoute(
    _FormScreen(title: title, detail: detail, done: done ?? t('done'), lines: lines, check: check),
    hasPerson: false,
  ),
);

class _FormScreen extends StatefulWidget {
  const _FormScreen({
    required this.title,
    required this.detail,
    required this.done,
    required this.lines,
    required this.check,
  });

  final String title;

  /// A word of help under the title. Empty for none.
  final String detail;
  final String done;
  final List<FormLine> lines;
  final Future<FormProblem?> Function(List<String> texts)? check;

  @override
  State<_FormScreen> createState() => _FormScreenState();
}

class _FormScreenState extends State<_FormScreen> {
  static const _width = 620.0;

  late final _texts = FormTexts(widget.lines);
  FormProblem? _problem;
  bool _isBusy = false;

  @override
  void dispose() {
    _texts.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_isBusy) {
      return;
    }

    final texts = _texts.values;
    final check = widget.check;
    if (check == null) {
      return Navigator.of(context).pop(texts);
    }

    setState(() => _isBusy = true);
    final problem = await check(texts);
    // On its way out it is still there, but no longer the page that goes.
    if (!mounted || !(ModalRoute.isActiveOf(context) ?? false)) {
      return;
    }

    if (problem == null) {
      return Navigator.of(context).pop(texts);
    }

    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    if (problem.line case final line?) {
      _texts.retype(line);
    }
  }

  void _forgetProblem() {
    if (_problem != null) {
      setState(() => _problem = null);
    }
  }

  @override
  Widget build(BuildContext context) => StepPage.suits(context) ? _buildStep() : _buildAtDesk();

  Widget _buildStep() => StepPage(
    title: widget.title,
    belowTitle: widget.detail.isEmpty
        ? null
        : Markable(
            child: Text(widget.detail, style: TextStyles.body.copyWith(color: Palette.textMuted)),
          ),
    hasFields: true,
    // They are beside each other there, and each needs some room.
    width: Room.of(context).isLow && widget.lines.length > 2 ? _width : StepPage.usualWidth,
    child: AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          FormFields(
            texts: _texts,
            // The title says it where there is only one.
            hasNames: widget.lines.length > 1,
            problem: _problem,
            onChange: _forgetProblem,
            onDone: _finish,
          ),
          ButtonRow(
            kind: RowKind.steps,
            actions: [mainStep(widget.done, isBusy: _isBusy, onSelect: _finish)],
          ),
        ],
      ),
    ),
  );

  Widget _buildAtDesk() => ColoredBox(
    color: Palette.background,
    child: RemoteArea(
      canFocus: false,
      onPress: goToNeighbour,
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
                    if (_problem case FormProblem(line: null, :final text))
                      Expanded(child: ProblemText(text, isBeside: true)),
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
              Expanded(child: ProblemText(problem.text, isBeside: true, align: TextAlign.end)),
          ],
        ),
      ),
    DeskField(
      controller: _texts.textOf(index),
      label: line.label,
      hint: line.hint,
      focusNode: _texts.nodeOf(index),
      isAutofocused: index == _texts.start,
      isSecret: line.isSecret,
      autofillHints: line.autofillHints,
      onChanged: (_) => _forgetProblem(),
      onDone: () => _texts.goOn(index, onDone: _finish),
    ),
  ];
}

/// The one thing that most people want on a page with one step. Meanwhile it shows that it [isBusy].
RowAction mainStep(String label, {IconData? icon, bool isBusy = false, required VoidCallback onSelect}) => RowAction(
  label: label,
  icon: icon,
  picture: isBusy ? const Spinner(size: 20, color: Palette.onFocus) : null,
  isMain: true,
  onSelect: onSelect,
);

/// The lines of a form for a device in a hand, and below them what is wrong. On a page that is low they are beside each
/// other, because the keyboard takes half of it.
class FormFields extends StatelessWidget {
  const FormFields({
    super.key,
    required this.texts,
    this.hasNames = true,
    required this.problem,
    required this.onChange,
    required this.onDone,
  });

  static const _gap = 14.0;

  /// From the text in the last one to the end of the button below it, which should be in sight while someone types.
  static const _toButton = 100.0;

  /// For a line that says what is wrong.
  static const _problemHeight = 34.0;

  final FormTexts texts;

  /// Whether each has its name above it.
  final bool hasNames;
  final FormProblem? problem;
  final VoidCallback onChange;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    // Three of them have no room beside each other for the largest texts.
    final isBeside = Room.of(context).isLow && (texts.lines.length < 3 || !RoomText.isLarge(context));
    final fields = [
      for (final (index, line) in texts.lines.indexed) _buildField(context, index, line, isBeside: isBeside),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isBeside)
          Row(
            // Their names can take several lines.
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: _gap,
            children: [for (final field in fields) Expanded(child: field)],
          )
        else
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: _gap, children: fields),
        if (problem case FormProblem(:final text) when text.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 10), child: ProblemText(text)),
      ],
    );
  }

  Widget _buildField(BuildContext context, int index, FormLine line, {required bool isBeside}) {
    final isLast = index == texts.lines.length - 1;
    final height = DeskField.heightIn(context);
    final linesBelow = isBeside ? 0 : texts.lines.length - 1 - index;
    final below =
        linesBelow * (height + _gap + 24) +
        (_toButton + (problem == null ? 0 : _problemHeight)) * RoomText.growthOf(context);
    final room = Room.of(context);
    // The box itself comes first, below what the page goes out under.
    final most = MediaQuery.heightOf(context) - height - (room.hasLine ? room.titleTop : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (hasNames) ExcludeSemantics(child: Text(line.label, style: TextStyles.small)),
        DeskField(
          controller: texts.textOf(index),
          label: line.label,
          hint: line.hint,
          focusNode: texts.nodeOf(index),
          isAutofocused: index == texts.start,
          isSecret: line.isSecret,
          keyboard: line.keyboard,
          isFollowed: !isLast,
          roomBelow: min(below, max(DeskText.roomAround, most)),
          autofillHints: line.autofillHints,
          onChanged: (_) => onChange(),
          onDone: () => texts.goOn(index, onDone: onDone),
        ),
      ],
    );
  }
}

/// What is wrong, read aloud as soon as it is there.
class ProblemText extends StatelessWidget {
  const ProblemText(this.text, {super.key, this.isBeside = false, this.align});

  final String text;

  /// Whether it shares a line with something else.
  final bool isBeside;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Markable(
      child: Text(
        text,
        textAlign: align,
        style: isBeside
            ? TextStyles.small.copyWith(color: Palette.accent)
            : TextStyles.body.copyWith(color: Palette.problem),
      ),
    ),
  );
}
