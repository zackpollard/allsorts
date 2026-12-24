import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'button_row.dart';
import 'markable.dart';
import 'panel.dart';
import 'room.dart';
import 'sheet.dart';
import 'way_back.dart';

/// Asks something over whatever is on screen. Returns null when dismissed. With [onBack], Back is an answer too,
/// and null means that the app itself took the question away. The remote starts on the first answer.
Future<T?> askQuestion<T>(
  BuildContext context, {
  required String title,
  required List<(String label, T value)> answers,
  String? detail,
  T? onBack,
}) => showOver<T>(
  context,
  (context) => PopScope(
    canPop: onBack == null,
    onPopInvokedWithResult: (didPop, _) => didPop ? null : Navigator.of(context).pop(onBack),
    child: QuestionPanel(
      title: title,
      detail: detail,
      below: ButtonRow(
        kind: RowKind.choices,
        isAutofocused: true,
        actions: [
          for (final (label, value) in answers)
            RowAction(label: label, onSelect: () => Navigator.of(context).pop(value)),
        ],
      ),
    ),
  ),
);

/// Shows a [QuestionPanel] over whatever is on screen, until someone leaves it.
Future<T?> showOver<T>(BuildContext context, WidgetBuilder panel) => Navigator.of(context).push<T>(OverRoute(panel));

/// A question, with its answers [below]. It stands in the middle of the page. Where that is the size of a phone it is a
/// [Panel] instead, so that the answers are near a thumb.
class QuestionPanel extends StatelessWidget {
  const QuestionPanel({super.key, required this.title, required this.below, this.detail});

  static const _width = 820.0;
  static const _radius = 16.0;

  final String title;
  final String? detail;
  final Widget below;

  @override
  Widget build(BuildContext context) => Room.of(context).isTight
      ? Panel(
          title: title,
          foot: below,
          child: switch (detail) {
            final String detail => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Markable(child: Text(detail, style: TextStyles.body)),
            ),
            null => const SizedBox.shrink(),
          },
        )
      : FadeTransition(opacity: ModalRoute.of(context)!.animation!, child: _buildInMiddle(context));

  Widget _buildInMiddle(BuildContext context) => ColoredBox(
    color: Palette.scrim,
    child: Beside(
      child: Center(
        child: Container(
          width: _width,
          margin: Room.marginsOf(context),
          padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 40),
          decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(_radius)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Markable(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 14,
                  children: [
                    MarkableLine(
                      child: Text(
                        title,
                        style: TextStyles.title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (detail case final String detail)
                      Text(
                        detail,
                        style: TextStyles.body,
                        textAlign: TextAlign.center,
                        maxLines: 14,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 30),
              below,
            ],
          ),
        ),
      ),
    ),
  );
}
