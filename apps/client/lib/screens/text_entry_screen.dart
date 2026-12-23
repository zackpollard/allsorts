import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/text_input.dart';
import '../theme.dart';

/// Asks for one line of text. Returns null when left with Back.
Future<String?> enterText(
  BuildContext context, {
  required String title,
  String detail = '',
  String initial = '',
  bool isSecret = false,
  List<String> shortcuts = const [],
}) => Navigator.of(context).push(
  screenRoute(
    TextEntryScreen(title: title, detail: detail, initial: initial, isSecret: isSecret, shortcuts: shortcuts),
    hasPerson: false,
  ),
);

class TextEntryScreen extends StatefulWidget {
  const TextEntryScreen({
    super.key,
    required this.title,
    required this.detail,
    required this.initial,
    required this.isSecret,
    required this.shortcuts,
  });

  final String title;

  /// A word of help under the title. Empty for none.
  final String detail;
  final String initial;
  final bool isSecret;
  final List<String> shortcuts;

  @override
  State<TextEntryScreen> createState() => _TextEntryScreenState();
}

class _TextEntryScreenState extends State<TextEntryScreen> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Center(
      child: SizedBox(
        width: 760,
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
            const SizedBox(height: 18),
            TextInput(
              controller: _text,
              shortcuts: widget.shortcuts,
              isSecret: widget.isSecret,
              onDone: () => Navigator.of(context).pop(_text.text),
            ),
          ],
        ),
      ),
    ),
  );
}
