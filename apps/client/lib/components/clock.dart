import 'dart:async';

import 'package:flutter/widgets.dart';

import '../format.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'observe.dart';

/// Builds again at the start of every minute.
class EveryMinute extends StatefulWidget {
  const EveryMinute({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends State<EveryMinute> {
  late final Services _services = ServicesScope.of(context);
  late Timer _next;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void dispose() {
    _next.cancel();
    super.dispose();
  }

  void _wait() => _next = Timer(Duration(seconds: 60 - _services.now().second), () => setState(_wait));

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
      builder: (context, now) => Text(formatTime(now), style: TextStyles.label.copyWith(color: Palette.textMuted)),
    ),
  );
}
