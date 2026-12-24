import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/page_clicks.dart';
import '../../components/question.dart';
import '../../components/room.dart';
import '../../components/stay_awake.dart';
import '../../components/toasts.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../input/tab_stops.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../unnoted.dart';
import 'book_screen.dart';
import 'place_bar.dart';

/// What reading a text and reading a comic have in common: turning pages with the remote, the buttons that
/// come up over the page, and what follows the last page.
class ReaderFrame extends StatefulWidget {
  const ReaderFrame({
    super.key,
    required this.item,
    required this.detail,
    required this.direction,
    required this.places,
    required this.actions,
    required this.onTurn,
    required this.child,
    this.isVertical = false,
    this.onPress,
    this.onHold,
    this.onBack,
  });

  final BaseItemDto item;

  /// Where in the book the page is.
  final String detail;

  /// Which way the book is read.
  final TextDirection direction;
  final BookPlaces places;

  /// The buttons. Those that show something on the page itself call `hide` first.
  final List<RowAction> Function(VoidCallback hide) actions;

  /// Goes on with 1 and back with -1. Returns false where the book ends.
  final Future<bool> Function(int direction, {required bool isRepeat}) onTurn;
  final Widget child;

  /// Whether up and down go through the book as well.
  final bool isVertical;

  /// Sees every press on the page first. Returns whether it used it.
  final bool Function(RemotePress press)? onPress;

  /// Called when select is held down on the page.
  final VoidCallback? onHold;

  /// Ends what was begun on the page. Null when Back leaves the book.
  final VoidCallback? onBack;

  @override
  State<ReaderFrame> createState() => _ReaderFrameState();
}

class _ReaderFrameState extends State<ReaderFrame> {
  final _page = FocusNode();
  final _bar = FocusNode();
  final _buttons = FocusNode();
  bool _hasControls = false;
  bool _isAsking = false;

  @override
  void dispose() {
    _page.dispose();
    _bar.dispose();
    _buttons.dispose();
    super.dispose();
  }

  void _show() {
    setState(() => _hasControls = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _buttons.requestFocus());
  }

  void _hide() {
    setState(() => _hasControls = false);
    _page.requestFocus();
  }

  bool _onPagePress(RemotePress press) {
    if (press.key.isMedia && SessionScope.of(context).music.song.value != null) {
      return false;
    }

    if (widget.onPress?.call(press) ?? false) {
      return true;
    }

    if (_directionOf(press.key) case final int direction) {
      unawaited(_turn(direction, isRepeat: press.isRepeat));
      return true;
    }

    switch (press.key) {
      case RemoteKey.select || RemoteKey.up || RemoteKey.down when !press.isRepeat:
        _show();
      case _:
        return false;
    }
    return true;
  }

  bool _onControlsPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _buttons.hasFocus:
        _bar.requestFocus();
      case RemoteKey.down when _bar.hasFocus:
        _buttons.requestFocus();
      case RemoteKey.up when !press.isRepeat:
        _hide();
      case _:
        return false;
    }
    return true;
  }

  bool _onPageTab(TabPress _) {
    _show();
    return true;
  }

  /// Goes round here, because the page behind them has nothing to press.
  bool _onControlsTab(TabPress press) {
    enterTabStop(_buttons.hasFocus ? _bar : _buttons, press);
    return true;
  }

  /// 1 for keys that go on in this book, -1 for keys that go back. On a screen that is mirrored, so are the keys.
  int? _directionOf(RemoteKey key) => switch (key) {
    RemoteKey.right ||
    RemoteKey.left => (key == RemoteKey.right) == (widget.direction == Directionality.of(context)) ? 1 : -1,
    RemoteKey.down when widget.isVertical => 1,
    RemoteKey.up when widget.isVertical => -1,
    RemoteKey.channelDown || RemoteKey.next || RemoteKey.forward => 1,
    RemoteKey.channelUp || RemoteKey.previous || RemoteKey.rewind => -1,
    _ => null,
  };

  Future<void> _turn(int direction, {required bool isRepeat}) async {
    final services = ServicesScope.of(context);
    try {
      final hasTurned = await widget.onTurn(direction, isRepeat: isRepeat);
      if (!hasTurned && direction > 0 && !isRepeat && mounted) {
        await _askWhatNext();
      }
    } on Exception catch (error, stack) {
      services.logger.error('Could not turn the page', error, stack);
      services.toasts.show(Toast(t('page_failed'), icon: AppIcons.error, subject: 'page'));
    }
  }

  Future<void> _askWhatNext() async {
    if (_isAsking) {
      return;
    }

    _isAsking = true;
    try {
      final books = SessionScope.of(context).books;
      final logger = ServicesScope.of(context).logger;
      final next = await holdWhile(
        context,
        books.getNext(widget.item).onError<Exception>((error, stack) {
          logger.error('Could not find the next book', error, stack);
          return null;
        }),
      );
      if (!mounted) {
        return;
      }

      final answer = await askQuestion<(BaseItemDto?,)>(
        context,
        title: t('book_end'),
        answers: [
          if (next != null) (t('read_next', {'title': next.name ?? ''}), (next,)),
          (t('close_book'), (null,)),
        ],
      );
      if (!mounted || answer == null) {
        return;
      }

      final navigator = Navigator.of(context);
      if (answer.$1 case final BaseItemDto next) {
        unawaited(navigator.pushReplacement(screenRoute<void>(BookScreen(itemId: next.id!), hasCorner: false)));
      } else {
        navigator.pop();
      }
    } finally {
      _isAsking = false;
    }
  }

  @override
  Widget build(BuildContext context) => BackForKeys(
    isKept: _hasControls,
    isBegun: widget.onBack != null,
    onBack: () => _hasControls ? _hide() : widget.onBack!(),
    child: Stack(
      fit: StackFit.expand,
      children: [
        RemoteArea(
          focusNode: _page,
          isAutofocused: true,
          onPress: _onPagePress,
          onTab: _onPageTab,
          onHold: widget.onHold,
          child: PageClicks(
            onPress: (press) => _hasControls ? _hide() : _onPagePress(press),
            onTurn: (direction) => unawaited(_turn(direction, isRepeat: false)),
            onHold: widget.onHold,
            isBusy: _hasControls,
            child: StayAwake(limit: readingLimit, child: widget.child),
          ),
        ),
        if (_hasControls)
          RemoteArea(
            onPress: _onControlsPress,
            onTab: _onControlsTab,
            canFocus: false,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_buildTitle(), _buildControls()],
            ),
          ),
      ],
    ),
  );

  Widget _buildTitle() => Container(
    padding: Room.marginsOf(context, top: 28).copyWith(bottom: 60),
    decoration: const BoxDecoration(gradient: _fromTop),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.item.name ?? '', style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(widget.detail, style: TextStyles.small, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        const UnnotedSign(padding: EdgeInsetsDirectional.only(start: 20)),
      ],
    ),
  );

  static const _fromTop = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Palette.background, Palette.clear],
    stops: [0.55, 1],
  );
  static const _fromBottom = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Palette.background, Palette.clear],
    stops: [0.6, 1],
  );

  Widget _buildControls() => Container(
    padding: Room.marginsOf(context, bottom: 28).copyWith(top: 80),
    decoration: const BoxDecoration(gradient: _fromBottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Directionality(
          textDirection: widget.direction,
          child: PlaceBar(places: _places, focusNode: _bar),
        ),
        const SizedBox(height: 12),
        ButtonRow(focusNode: _buttons, actions: widget.actions(_hide)),
      ],
    ),
  );

  BookPlaces get _places => BookPlaces(
    count: widget.places.count,
    current: widget.places.current,
    describe: widget.places.describe,
    onChoose: (place) {
      _hide();
      widget.places.onChoose(place);
    },
  );
}
