import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../constants.dart';
import '../i18n.dart';
import '../input/remote.dart';
import '../platform/platform.dart';
import '../theme.dart';
import 'message_panel.dart';
import 'observe.dart';

/// Around the whole app on the screen of a car. The car hides every app itself while it drives, but not every time: Google's own
/// leaves one uncovered that has played before and does not now. Nobody who drives may use a page. What plays goes on, and the
/// car has buttons for that.
class ParkedGate extends StatefulWidget {
  const ParkedGate({super.key, required this.car, required this.child});

  final Observable<CarState> car;
  final Widget child;

  @override
  State<ParkedGate> createState() => _ParkedGateState();
}

class _ParkedGateState extends State<ParkedGate> {
  bool get _isShut => widget.car.value == CarState.driving;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  /// The page beneath keeps the focus, for when it is back.
  KeyEventResult _onKey(KeyEvent event) =>
      _isShut && !isMediaKey(event.logicalKey) ? KeyEventResult.handled : KeyEventResult.ignored;

  @override
  Widget build(BuildContext context) => Observe(
    widget.car,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _isShut,
          child: TickerMode(enabled: !_isShut, child: widget.child),
        ),
        if (_isShut)
          ColoredBox(
            color: Palette.background,
            child: MessagePanel(message: t('car_drives', {'app': appName})),
          ),
      ],
    ),
  );
}
