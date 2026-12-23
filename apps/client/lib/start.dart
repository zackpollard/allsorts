import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'constants.dart';
import 'i18n.dart';
import 'input/remote.dart';
import 'components/message_panel.dart';
import 'components/spinner.dart';
import 'components/tv_canvas.dart';
import 'scope.dart';
import 'theme.dart';

/// Shows the app once [load] has found out what it needs, or else what is in the way. Never nothing.
Future<void> startApp(Future<Services> Function() load, {required Logger logger}) async {
  runApp(const _Page(child: Center(child: Spinner())));
  try {
    runApp(ClientApp(services: await load().timeout(startLimit)));
  } on Object catch (error, stack) {
    logger.error('Could not start', error, stack);
    runApp(
      _StartFailure(
        error: error,
        onRetry: () => unawaited(startApp(load, logger: logger)),
      ),
    );
  }
}

/// Stands on nothing that may be what failed, such as the TV's own answers or the file with the texts.
class _StartFailure extends StatelessWidget {
  const _StartFailure({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  static String get _picture => thisDevice == DeviceKind.computer ? 'picture' : 'photo';

  bool _onPress(RemotePress press) {
    if (press.key != RemoteKey.select || press.isRepeat) {
      return false;
    }

    onRetry();
    return true;
  }

  @override
  Widget build(BuildContext context) => _Page(
    child: RemoteArea(
      isAutofocused: true,
      onPress: _onPress,
      child: Column(
        children: [
          Expanded(
            child: MessagePanel(
              message: '$appName could not start.\nA $_picture of this page helps to find out why.',
              action: 'Try again',
              isFocused: true,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Sizes.gutter, 0, Sizes.gutter, 40),
            child: Text(
              '$error\n$appName $appVersion',
              style: TextStyles.small,
              textAlign: TextAlign.center,
              maxLines: 9,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );
}

/// What a screen needs that is not inside [ClientApp].
class _Page extends StatelessWidget {
  const _Page({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: RepaintBoundary(
      key: rootBoundary,
      child: ColoredBox(
        color: Palette.background,
        child: TypefaceScope(child: TvCanvas(child: child)),
      ),
    ),
  );
}
