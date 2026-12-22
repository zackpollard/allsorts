import 'package:flutter/widgets.dart';

import '../app.dart';
import '../components/tv_keyboard.dart';
import '../theme.dart';

/// Asks for one line of text. Returns null when left with Back.
Future<String?> enterText(
  BuildContext context, {
  required String title,
  String initial = '',
  bool isSecret = false,
  List<String> shortcuts = const [],
}) => Navigator.of(
  context,
).push(screenRoute(TextEntryScreen(title: title, initial: initial, isSecret: isSecret, shortcuts: shortcuts)));

class TextEntryScreen extends StatefulWidget {
  const TextEntryScreen({
    super.key,
    required this.title,
    required this.initial,
    required this.isSecret,
    required this.shortcuts,
  });

  final String title;
  final String initial;
  final bool isSecret;
  final List<String> shortcuts;

  @override
  State<TextEntryScreen> createState() => _TextEntryScreenState();
}

class _TextEntryScreenState extends State<TextEntryScreen> {
  late String _value = widget.initial;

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
            const SizedBox(height: 18),
            TextFieldView(value: widget.isSecret ? '•' * _value.length : _value),
            const SizedBox(height: 26),
            TvKeyboard(
              shortcuts: widget.shortcuts,
              onType: (text) => setState(() => _value += text),
              onErase: () => setState(() => _value = _value.characters.skipLast(1).string),
              onDone: () => Navigator.of(context).pop(_value),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Shows what has been typed so far, always keeping the end in view.
class TextFieldView extends StatelessWidget {
  const TextFieldView({super.key, required this.value, this.hint = ''});

  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) => Directionality(
    // Our keyboard types from left to right.
    textDirection: TextDirection.ltr,
    child: Container(
      height: 58,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(Sizes.radius),
        border: Border.all(color: Palette.surfaceRaised, width: 2),
      ),
      child: Row(
        children: [
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Text(value, style: TextStyles.heading, maxLines: 1),
            ),
          ),
          Container(width: 2, height: 26, margin: const EdgeInsets.only(left: 2, right: 8), color: Palette.accent),
          if (value.isEmpty) Text(hint, style: TextStyles.heading.copyWith(color: Palette.textMuted)),
        ],
      ),
    ),
  );
}
