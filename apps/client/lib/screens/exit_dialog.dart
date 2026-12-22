import 'dart:async';

import 'package:flutter/widgets.dart';

import '../components/button_row.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';

/// Samsung asks TV apps to check before closing, and Back is easily pressed once too often.
Future<void> confirmExit(BuildContext context) async {
  final platform = ServicesScope.of(context).platform;
  final isLeaving = await Navigator.of(context).push<bool>(
    PageRouteBuilder(
      opaque: false,
      transitionDuration: routeDuration,
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
      pageBuilder: (context, _, _) => ColoredBox(
        color: Palette.scrim,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 30,
            children: [
              Text(t('exit_question', {'app': appName}), style: TextStyles.title),
              ButtonRow(
                isAutofocused: true,
                actions: [
                  RowAction(label: t('exit'), onSelect: () => Navigator.of(context).pop(true)),
                  RowAction(label: t('stay'), onSelect: () => Navigator.of(context).pop(false)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (isLeaving ?? false) {
    unawaited(platform.exit());
  }
}
