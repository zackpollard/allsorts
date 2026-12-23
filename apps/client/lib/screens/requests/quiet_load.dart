import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../scope.dart';

/// Asks the service for requests for something a page can do without. Without an answer nobody hears of it.
class QuietLoad<T extends Object> extends StatefulWidget {
  const QuietLoad({super.key, required this.load, required this.builder, this.isReady = true, this.about});

  final Future<T?> Function() load;

  /// Nothing is asked before everything else on the page is there.
  final bool isReady;

  /// What the answer depends on. Asks again when it changes.
  final Object? about;

  /// Gets null as long as there is no answer, and when nobody is connected any more.
  final Widget Function(BuildContext context, T? answer, VoidCallback reload) builder;

  @override
  State<QuietLoad<T>> createState() => _QuietLoadState<T>();
}

class _QuietLoadState<T extends Object> extends State<QuietLoad<T>> {
  late final SeerrConnection _seerr = SessionScope.of(context).seerr;
  late final void Function() _stop;
  T? _answer;
  int _question = 0;

  @override
  void initState() {
    super.initState();
    _stop = _seerr.state.listen((_) => _load());
    _load();
  }

  @override
  void didUpdateWidget(QuietLoad<T> old) {
    super.didUpdateWidget(old);
    if (old.isReady != widget.isReady || old.about != widget.about) {
      _load();
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  /// What is there stays while this asks again, and when that fails.
  void _load() {
    if (!mounted) {
      return;
    }

    final question = ++_question;
    if (_seerr.state.value != SeerrState.on) {
      setState(() => _answer = null);
    } else {
      unawaited(widget.isReady ? _ask(question) : _seerr.prepare());
    }
  }

  Future<void> _ask(int question) async {
    final logger = ServicesScope.of(context).logger;
    try {
      final answer = await widget.load();
      if (mounted && question == _question) {
        setState(() => _answer = answer);
      }
    } on Exception catch (error) {
      logger.debug('The page does without the service for requests: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _answer, _load);
}
