import 'dart:async';

import 'package:flutter/widgets.dart';

import '../format.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'kept_page.dart';
import 'observe.dart';

/// Builds again at the start of every minute, and when it turns out to be another time.
class EveryMinute extends StatefulWidget {
  const EveryMinute({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends State<EveryMinute> {
  late final Services _services = ServicesScope.of(context);
  late final void Function() _stop;
  late Timer _next;

  @override
  void initState() {
    super.initState();
    _stop = _services.clock.leaps.listen((_) => _start());
    _wait();
  }

  @override
  void dispose() {
    _stop();
    _next.cancel();
    super.dispose();
  }

  void _start() {
    _next.cancel();
    setState(_wait);
  }

  void _wait() =>
      _next = Timer(Duration(seconds: 60 - _services.now().second), () => KeptPage.whenShown(context, _start));

  @override
  Widget build(BuildContext context) => widget.builder(context, _services.now());
}

/// The time of day in a corner.
class Clock extends StatelessWidget {
  const Clock({super.key});

  @override
  Widget build(BuildContext context) => Observe(
    reading,
    builder: (context, _) => EveryMinute(
      // By itself, or a screen reader takes the whole page for it.
      builder: (context, now) => Semantics(
        container: true,
        child: Text(formatTime(now), style: TextStyles.label.copyWith(color: Palette.textMuted)),
      ),
    ),
  );
}
