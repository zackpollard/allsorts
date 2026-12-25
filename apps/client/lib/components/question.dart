import 'dart:async';

import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'button_row.dart';
import 'edges.dart';
import 'markable.dart';
import 'panel.dart';
import 'room.dart';
import 'room_text.dart';
import 'sheet.dart';
import 'way_back.dart';

/// Asks something over whatever is on screen. Returns null when dismissed. With [onBack], Back is an answer too,
/// and null means that the app itself took the question away, such as when [until] completes. The remote starts on the
/// first answer.
Future<T?> askQuestion<T>(
  BuildContext context, {
  required String title,
  required List<(String label, T value)> answers,
  String? detail,
  T? onBack,
  Future<void>? until,
}) => showOver<T>(
  context,
  until: until,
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

/// Shows a [QuestionPanel] over whatever is on screen, until someone leaves it or [until] completes.
Future<T?> showOver<T>(BuildContext context, WidgetBuilder panel, {Future<void>? until}) {
  final route = OverRoute<T>(panel, from: context);
  unawaited(until?.then((_) => route.leave()));
  return Navigator.of(context).push(route);
}

/// A question, with its answers [below]. It stands in the middle of the page. Where that is the size of a phone it is a
/// [Panel] instead, so that the answers are near a thumb.
class QuestionPanel extends StatelessWidget {
  const QuestionPanel({super.key, required this.title, required this.below, this.detail});

  static const _width = 820.0;
  static const _radius = 16.0;

  /// Up to where texts can grow and several answers still leave room for the question. A page that is low has none to spare.
  static double _mostGrowthIn(Room room) => room.isLow ? 1 : 2;

  final String title;
  final String? detail;
  final Widget below;

  @override
  Widget build(BuildContext context) => switch (Room.of(context)) {
    final Room room when room.isTight && RoomText.growthOf(context) > _mostGrowthIn(room) => _buildInOne(),
    Room(isTight: true) => Panel(
      title: title,
      foot: below,
      child: switch (detail) {
        final String detail => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Markable(child: Text(detail, style: TextStyles.body)),
        ),
        null => const SizedBox.shrink(),
      },
    ),
    _ => FadeTransition(opacity: ModalRoute.of(context)!.animation!, child: _buildInMiddle(context)),
  };

  /// All of it scrolls as one, the answers after the question.
  Widget _buildInOne() => Panel(
    title: null,
    child: Builder(
      builder: (context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(8, 0, 8, 12 + WithinEdges.lowerOf(context)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 18,
          children: [
            Text(title, style: TextStyles.title),
            if (detail case final String detail) Markable(child: Text(detail, style: TextStyles.body)),
            below,
          ],
        ),
      ),
    ),
  );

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
