import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../dev/timing.dart';
import '../i18n.dart';
import '../icons.dart';
import '../scope.dart';
import '../screens/requests/request_texts.dart';
import '../screens/downloads/here_view.dart';
import '../screens/send_report.dart';
import '../theme.dart';
import 'button_row.dart';
import 'message_panel.dart';
import 'kept_page.dart';
import 'markable.dart';
import 'panel.dart';
import 'pull_to_load.dart';
import 'quiet_panel.dart';
import 'room.dart';
import 'sheet.dart';

/// Loads something, shows it, and loads it again whenever [reloadOn] changes.
/// What is on screen stays there until the new version arrives. While the server cannot be reached,
/// it tries again by itself.
class LoadView<T> extends StatefulWidget {
  const LoadView({
    super.key,
    required this.load,
    required this.builder,
    this.about,
    this.reloadOn,
    this.update,
    this.interval,
    this.focusNode,
    this.placeholder,
    this.onFailure,
    this.isPulled = true,
  });

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;

  /// What [load] is about, for a view that goes from one thing to another. What was loaded for each of them is there at
  /// once when it comes back to that, and loaded again.
  final Object? about;
  final Observable<int>? reloadOn;

  /// What is known at once when [reloadOn] changes, for the time until it has been loaded again.
  final T Function(T data)? update;

  /// How often to load it again, for things the server does not tell about.
  final Duration? interval;

  /// What the content takes. Until then the spinner has it, or the button to try again.
  final FocusNode? focusNode;

  /// Shown until there is something, instead of a spinner.
  final Widget? placeholder;

  /// What to show when loading fails, instead of a message with a button to try again.
  final Widget Function(BuildContext context, Object error, VoidCallback retry)? onFailure;

  /// Whether pulling down the list in it loads it again. Not where that only holds lists that load by themselves.
  final bool isPulled;

  @override
  State<LoadView<T>> createState() => _LoadViewState<T>();
}

class _LoadViewState<T> extends State<LoadView<T>> {
  late final void Function()? _stop;

  /// The one that this is a part of. Whoever pulls that down means all of the page.
  late final _LoadViewState<Object?>? _around = context.findAncestorStateOfType();
  final _inside = <_LoadViewState<Object?>>{};

  /// What was loaded for each [LoadView.about], as long as nothing has changed.
  final _known = <Object?, T>{};
  T? _data;
  bool _isLoaded = false;
  Exception? _error;
  int _attempt = 0;
  Timer? _next;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    _around?._inside.add(this);
    _stop = widget.reloadOn?.listen((_) => _onChange());
    if (widget.interval case final Duration interval) {
      _again = Timer.periodic(interval, (_) => _isLoaded ? _loadLater() : null);
    }
    _load();
  }

  @override
  void dispose() {
    _attempt++;
    _around?._inside.remove(this);
    _next?.cancel();
    _again?.cancel();
    _stop?.call();
    super.dispose();
  }

  @override
  void didUpdateWidget(LoadView<T> old) {
    super.didUpdateWidget(old);
    if (old.about != widget.about) {
      _isLoaded = _known.containsKey(widget.about);
      _data = _known[widget.about];
      _error = null;
      _load();
    }
  }

  void _onChange() {
    _known.clear();
    if (widget.update case final update? when _isLoaded) {
      setState(() => _data = update(_data as T));
    }
    _loadLater();
  }

  /// Once somebody sees it, for what nobody has asked for.
  void _loadLater() => KeptPage.whenShown(context, _load);

  Future<void> _load() async {
    final attempt = ++_attempt;
    _next?.cancel();
    try {
      final data = await widget.load();
      if (attempt == _attempt) {
        mark(Moment.content);
        setState(() {
          _known[widget.about] = data;
          _data = data;
          _isLoaded = true;
          _error = null;
        });
      }
    } on Exception catch (error, stack) {
      if (attempt != _attempt) {
        return;
      }

      if (_error == null) {
        ServicesScope.of(context).logger.error('Loading failed', error, stack);
      }
      setState(() => _error = error);
      if (error is ServerUnreachable && !_isLoaded) {
        _next = Timer(retryDelay, _loadLater);
      }
    }
  }

  Future<void> _pull() async {
    await Future.wait([_load(), for (final view in _inside) view._pull()]);
    if (_error case final error?) {
      throw error;
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  /// All of it, because a [LoadView.placeholder] can be what comes after it as well, and keeps its state then.
  @override
  Widget build(BuildContext context) =>
      widget.isPulled ? PullToLoad(onLoad: _pull, child: _buildContent()) : _buildContent();

  Widget _buildContent() {
    if (_isLoaded) {
      return widget.builder(context, _data as T);
    }

    if (_error case final error?) {
      return widget.onFailure?.call(context, error, _retry) ??
          ErrorPanel.of(error, focusNode: widget.focusNode, onRetry: _retry);
    }

    return widget.placeholder ?? LoadingPanel(focusNode: widget.focusNode);
  }
}

String describeError(Object error) => _explain(error) ?? t('error_unexpected');

/// Null for what nobody expected.
String? _explain(Object error) => switch (error) {
  CertificateNotTrusted(isClockUnset: true) => t('error_clock_unset'),
  CertificateNotTrusted() => t('error_not_trusted'),
  SeerrRefused(:final reason) => describeRefusal(reason),
  SeerrUnreachable() => t('requests_away'),
  ServerUnreachable() => t('error_server_unreachable'),
  RequestRejected(isUnauthorized: true) => t('error_signed_out'),
  PlaybackNotAllowed() => t('player_error_not_allowed'),
  _ => null,
};

class ErrorPanel extends StatelessWidget {
  const ErrorPanel({
    super.key,
    required this.message,
    required this.onRetry,
    this.focusNode,
    this.otherActions = const [],
    this.isOdd = false,
    this.isAway = false,
  });

  /// With a [message] for what is no surprise in this place.
  ErrorPanel.of(
    Object error, {
    super.key,
    String? message,
    required this.onRetry,
    this.focusNode,
    this.otherActions = const [],
  }) : message = message ?? describeError(error),
       isOdd = message == null && _explain(error) == null,
       isAway = error is ServerUnreachable;

  final String message;

  /// Whether a report may help to find out what is wrong.
  final bool isOdd;

  /// Whether the server is out of reach. Then what is on this device is worth a look.
  final bool isAway;
  final VoidCallback onRetry;
  final List<RowAction> otherActions;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => InMiddle(
    child: Padding(
      padding: Room.of(context).isAmple || Panel.isAside(context) ? EdgeInsets.zero : Room.marginsOf(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 20,
        children: [
          if (!Room.of(context).isLow) const Icon(AppIcons.error, size: 52, color: Palette.textMuted),
          Markable(
            child: Text(message, style: TextStyles.heading, textAlign: TextAlign.center),
          ),
          ButtonRow(
            kind: RowKind.choices,
            focusNode: focusNode,
            isAutofocused: true,
            actions: [
              RowAction(label: t('try_again'), onSelect: onRetry),
              if (isAway) ?_wayHere(context),
              ...otherActions,
              if (isOdd && SessionScope.maybeOf(context) != null)
                RowAction(label: t('report_send'), onSelect: () => unawaited(reportToServer(context))),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Instead of a list that could not be loaded. The list itself tries it again when somebody presses select.
class ListFailure extends StatelessWidget {
  const ListFailure(this.failure, {super.key, required this.isFocused});

  final Object failure;
  final bool isFocused;

  @override
  Widget build(BuildContext context) => MessagePanel(
    icon: AppIcons.error,
    message: describeError(failure),
    action: t('try_again'),
    other: failure is ServerUnreachable ? _wayHere(context) : null,
    isFocused: isFocused,
  );
}

/// What is on this device is worth a look while the server is out of reach. Null when there is nothing.
RowAction? _wayHere(BuildContext context) => SessionScope.maybeOf(context)?.here?.hasAny ?? false
    ? RowAction(label: t('on_this_device'), icon: AppIcons.downloaded, onSelect: () => openHere(context))
    : null;
