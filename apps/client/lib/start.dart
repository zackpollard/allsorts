import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'constants.dart';
import 'i18n.dart';
import 'input/remote.dart';
import 'components/button_row.dart';
import 'components/edges.dart';
import 'components/message_panel.dart';
import 'components/spinner.dart';
import 'components/tv_canvas.dart';
import 'running.dart';
import 'scope.dart';
import 'theme.dart';

/// Shows the app once [load] has found out what it needs, or else what is in the way. Never nothing.
Future<void> startApp(Future<Services> Function() load, {required Logger logger}) async {
  runApp(const _Page(child: Center(child: Spinner())));
  try {
    runApp(ClientApp(running: Running(await load().timeout(startLimit))));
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
class _StartFailure extends StatefulWidget {
  const _StartFailure({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  State<_StartFailure> createState() => _StartFailureState();
}

class _StartFailureState extends State<_StartFailure> {
  bool _isCopied = false;

  String get _details => '${widget.error}\n$appName $appVersion';

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _details));
    if (mounted) {
      setState(() => _isCopied = true);
    }
  }

  bool _onPress(RemotePress press) {
    if (press.key != RemoteKey.select || press.isRepeat) {
      return false;
    }

    widget.onRetry();
    return true;
  }

  @override
  Widget build(BuildContext context) => _Page(
    child: Column(
      children: [
        Expanded(
          child: thisDevice == DeviceKind.tv
              ? RemoteArea(
                  isAutofocused: true,
                  onPress: _onPress,
                  child: const MessagePanel(
                    message: '$appName could not start.\nA photo of this page helps to find out why.',
                    action: 'Try again',
                    isFocused: true,
                  ),
                )
              : _buildWithButtons(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Sizes.gutter, 0, Sizes.gutter, 40),
          child: Text(
            _details,
            style: TextStyles.small,
            textAlign: TextAlign.center,
            maxLines: 9,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );

  Widget _buildWithButtons() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 20,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          '$appName could not start.\nWhat it says below helps to find out why.',
          style: TextStyles.heading,
          textAlign: TextAlign.center,
        ),
      ),
      ButtonRow(
        isAutofocused: true,
        actions: [
          RowAction(label: 'Try again', onSelect: widget.onRetry),
          RowAction(id: 'copy', label: _isCopied ? 'Copied' : 'Copy', onSelect: () => unawaited(_copy())),
        ],
      ),
    ],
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
        child: TypefaceScope(
          // In a hand, a canvas as wide as that of a TV has letters that nobody can read.
          child: switch (thisDevice) {
            DeviceKind.tv || DeviceKind.computer => TvCanvas(child: child),
            DeviceKind.phone || DeviceKind.tablet || DeviceKind.other => WithinEdges(child: child),
          },
        ),
      ),
    ),
  );
}
