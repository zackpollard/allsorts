import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../theme.dart';
import 'button_row.dart';
import 'markable.dart';
import 'way_back.dart';

/// Asks something over whatever is on screen. Returns null when dismissed. With [onBack], Back is an answer too,
/// and null means that the app itself took the question away.
Future<T?> askQuestion<T>(
  BuildContext context, {
  required String title,
  required List<(String label, T value)> answers,
  String? detail,
  T? onBack,
}) => Navigator.of(context).push<T>(
  PageRouteBuilder(
    opaque: false,
    transitionDuration: routeDuration,
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    pageBuilder: (context, _, _) => PopScope(
      canPop: onBack == null,
      onPopInvokedWithResult: (didPop, _) => didPop ? null : Navigator.of(context).pop(onBack),
      child: ColoredBox(
        color: Palette.scrim,
        child: Beside(
          child: Center(
            child: Container(
              width: _width,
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
                        if (detail != null)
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
                  ButtonRow(
                    isAutofocused: true,
                    actions: [
                      for (final (label, value) in answers)
                        RowAction(label: label, onSelect: () => Navigator.of(context).pop(value)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

const _width = 820.0;
const _radius = 16.0;
