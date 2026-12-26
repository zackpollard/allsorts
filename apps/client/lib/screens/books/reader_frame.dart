import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/dialog.dart';
import '../../components/page_clicks.dart';
import '../../components/question.dart';
import '../../components/room.dart';
import '../../components/spoken_heading.dart';
import '../../components/stay_awake.dart';
import '../../components/toasts.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../input/tab_stops.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player/screen_hold.dart';
import '../unnoted.dart';
import 'book_screen.dart';
import 'place_bar.dart';

/// What reading a text and reading a comic have in common: turning pages with the remote or a finger, the buttons that
/// come up over the page, and what follows the last page.
class ReaderFrame extends StatefulWidget {
  const ReaderFrame({
    super.key,
    required this.item,
    required this.detail,
    required this.ends,
    required this.direction,
    required this.places,
    required this.actions,
    required this.onTurn,
    required this.builder,
    this.isVertical = false,
    this.onPress,
    this.onHold,
    this.onBack,
  });

  final BaseItemDto item;

  /// Where in the book the page is.
  final String detail;

  /// The same for a small page, beside the start and the end of its line.
  final (String, String) ends;

  /// Which way the book is read.
  final TextDirection direction;
  final BookPlaces places;

  /// The buttons. Those that show something on the page itself call `hide` first.
  final List<RowAction> Function(VoidCallback hide) actions;

  /// Goes on with 1 and back with -1. Returns false where the book ends.
  final Future<bool> Function(int direction, {required bool isRepeat}) onTurn;

  /// The page. It turns with what it is given, which does all that comes with it, also at the end of the book.
  final Widget Function(Future<void> Function(int direction) turn) builder;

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
  late final _hold = ScreenHold(ServicesScope.of(context).platform.screenCare);
  bool _hasControls = false;
  bool _isAsking = false;

  /// What the system has along its edges is not for reading, and comes with the buttons.
  @override
  void initState() {
    super.initState();
    _hold.showBars(isOn: false);
  }

  @override
  void dispose() {
    _hold.giveBack();
    _page.dispose();
    _bar.dispose();
    _buttons.dispose();
    super.dispose();
  }

  void _show() {
    _hold.showBars(isOn: true);
    setState(() => _hasControls = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _buttons.requestFocus());
  }

  void _hide() {
    _hold.showBars(isOn: false);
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
        unawaited(navigator.pushReplacement(bookRoute(BookScreen(itemId: next.id!))));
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
            child: StayAwake(
              limit: readingLimit,
              child: widget.builder((direction) => _turn(direction, isRepeat: false)),
            ),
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
              children: [
                _isInHand ? _buildHandTitle() : _buildTitle(),
                _isInHand ? _buildHandControls() : _buildControls(),
              ],
            ),
          ),
        PassingArrow(isNeeded: _hasControls),
      ],
    ),
  );

  bool get _isInHand => Hands.canTouch(context);

  /// Beside the way back.
  Widget _buildHandTitle() => Container(
    padding: Room.marginsOf(context, top: 0).copyWith(bottom: 40),
    decoration: const BoxDecoration(gradient: _fromTop),
    child: Padding(
      padding: const EdgeInsets.only(top: Room.lineTop),
      child: SizedBox(
        height: Sizes.corner,
        child: Row(
          children: [
            const SizedBox(width: fingerRoom),
            Expanded(
              child: SpokenHeading(
                child: Text(
                  widget.item.name ?? '',
                  style: TextStyles.label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(
              width: fingerRoom,
              child: Center(child: UnnotedSign(padding: EdgeInsetsDirectional.zero)),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildHandControls() {
    final style = TextStyles.small.copyWith(color: Palette.text, fontFeatures: const [FontFeature.tabularFigures()]);
    final (start, end) = widget.ends;
    return Container(
      padding: Room.marginsOf(context, bottom: 12).copyWith(top: 48),
      decoration: const BoxDecoration(gradient: _belowText),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _widest),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Directionality(
                textDirection: widget.direction,
                child: Row(
                  spacing: 12,
                  children: [
                    SpokenAside(child: Text(start, style: style)),
                    Expanded(
                      child: PlaceBar(places: _places, focusNode: _bar),
                    ),
                    SpokenAside(
                      child: Text(end, style: style.copyWith(color: Palette.textMuted)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ButtonRow(kind: RowKind.tiles, focusNode: _buttons, actions: widget.actions(_hide)),
            ],
          ),
        ),
      ),
    );
  }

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

  /// Of the line and the buttons in a hand.
  static const _widest = 560.0;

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

  /// Nothing of the page shows through the line.
  static const _belowText = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Palette.background, Palette.clear],
    stops: [0.78, 1],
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
