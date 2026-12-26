import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/channel_logo.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/sheet.dart';
import '../../components/tv_keyboard.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../i18n.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'number_sheet.dart';

/// Lets someone go to a channel by its number, over whatever is on screen. Returns null when they change their mind.
///
/// Starts with the digit that was pressed. Without one it waits for the first, as [openNumberSheet] does.
Future<BaseItemDto?> dialChannel(BuildContext context, {String? first}) async {
  if (first == null) {
    return openNumberSheet(context);
  }

  final dial = SessionScope.of(context).dial;
  if (dial.isOpen) {
    // Typed faster than the screen could follow, so whoever asked first gets the answer.
    dial.type(first);
    return null;
  }

  final choice = dial.open(first);
  return Navigator.of(context).push(_BoxRoute((_) => _DialScreen(choice: choice), from: context));
}

/// Asks for the number of a channel, with digits to tap where [hasNumberSheet] says so. Elsewhere there are keys on
/// screen for remotes without digits, and nothing where someone has a keyboard. Returns null when they change their mind.
Future<BaseItemDto?> openNumberSheet(BuildContext context) => Navigator.of(context).push(
  hasNumberSheet(context)
      ? OverRoute((_) => const _DialScreen(isSheet: true), from: context)
      : _BoxRoute((_) => const _DialScreen(), from: context),
);

/// Whether someone taps the number: with a finger, or wherever a sheet has all the page can show.
bool hasNumberSheet(BuildContext context) => switch (Hands.of(context)) {
  null => false,
  final hands => hands.hasFinger || Room.of(context).isNarrow,
};

/// A box in the corner. It is there as soon as someone types.
class _BoxRoute extends OverRoute<BaseItemDto> {
  _BoxRoute(super.builder, {required super.from});

  @override
  Duration get transitionDuration => focusDuration;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, _, Widget child) =>
      FadeTransition(opacity: animation, child: child);
}

class _DialScreen extends StatefulWidget {
  const _DialScreen({this.choice, this.isSheet = false});

  /// What the number typed so far leads to. Null while there is none yet.
  final Future<BaseItemDto?>? choice;

  /// Whether it is a [NumberSheet].
  final bool isSheet;

  @override
  State<_DialScreen> createState() => _DialScreenState();
}

class _DialScreenState extends State<_DialScreen> {
  late final ChannelDial _dial = SessionScope.of(context).dial;

  /// Someone can start on another number while this one is still fading out, and that one has to stay.
  bool _isTyping = false;

  /// Stays until there is a channel, because someone came here to choose one.
  bool get _wasAskedFor => widget.choice == null;

  late final bool _hasKeyboard = ServicesScope.of(context).platform.atHand.value.keyboard;

  bool get _hasKeys => _wasAskedFor && !_hasKeyboard && !widget.isSheet;

  @override
  void initState() {
    super.initState();
    if (widget.choice case final Future<BaseItemDto?> choice) {
      unawaited(_wait(choice));
    }
  }

  @override
  void dispose() {
    if (_isTyping) {
      _dial.cancel();
    }
    super.dispose();
  }

  void _type(String character) => _dial.isOpen
      ? _dial.type(character)
      : unawaited(
          _wait(_dial.open(character, goesByItself: !widget.isSheet || !MediaQuery.accessibleNavigationOf(context))),
        );

  Future<void> _wait(Future<BaseItemDto?> choice) async {
    _isTyping = true;
    final channel = await choice;
    _isTyping = false;
    if (!mounted || (channel == null && _wasAskedFor)) {
      return;
    }

    // Something that someone started from a phone can be on top by now.
    final route = ModalRoute.of(context)!;
    final navigator = Navigator.of(context);
    route.isCurrent ? navigator.pop(channel) : navigator.removeRoute(route, channel);
  }

  void _point(int index) => _dial.move(index - _dial.state.value!.index);

  void _choose(int index) {
    _point(index);
    _dial.confirm();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up:
        _dial.move(-1);
      case RemoteKey.down:
        _dial.move(1);
      case RemoteKey.select when !press.isRepeat:
        _dial.confirm();
      case _:
        break;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.isSheet
      ? _area(NumberSheet(dial: _dial, onType: _type, onChoose: _choose))
      : Beside(
          child: Align(
            alignment: AlignmentDirectional.topEnd,
            child: Padding(padding: Room.marginsOf(context, top: 40, bottom: 40), child: _area(_buildBox())),
          ),
        );

  Widget _area(Widget child) => RemoteArea(
    isAutofocused: !_hasKeys,
    canFocus: !_hasKeys,
    onPress: _onPress,
    onNumber: _type,
    onErase: _hasKeyboard || widget.isSheet ? _dial.erase : null,
    child: child,
  );

  Widget _buildBox() => Container(
    width: 400,
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(color: Palette.surface, borderRadius: BorderRadius.circular(16)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Observe(
          _dial.state,
          builder: (_, state) => _DialText(state: state, onPoint: _point, onChoose: _choose),
        ),
        if (_hasKeys) ...[
          const SizedBox(height: 20),
          TvKeyboard(layout: KeyboardLayout.digits, onType: _type, onErase: _dial.erase, onDone: _dial.confirm),
        ],
      ],
    ),
  );
}

class _DialText extends StatelessWidget {
  const _DialText({required this.state, required this.onPoint, required this.onChoose});

  /// More of them do not fit, and nobody has more.
  static const _mostMatches = 4;

  final DialState? state;
  final ValueChanged<int> onPoint;
  final ValueChanged<int> onChoose;

  @override
  Widget build(BuildContext context) {
    final state = this.state;
    final matches = state?.matches ?? const <BaseItemDto>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        Text(state?.text ?? '–', style: TextStyles.display),
        SizedBox(
          height: matches.length < 2 ? _Match.height : null,
          child: switch (state) {
            null => Text(t('channel_number_type'), style: TextStyles.body),
            DialState(isUnknown: true) => Text(t('channel_number_unknown'), style: TextStyles.body),
            DialState(:final Exception failure) => Text(describeError(failure), style: TextStyles.body),
            _ => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, channel) in matches.take(_mostMatches).indexed)
                  Pressable(
                    onPress: () => onChoose(index),
                    onHighlight: ({required isPointed}) => onPoint(index),
                    child: _Match(channel: channel, isChosen: matches.length > 1 && index == state.index),
                  ),
              ],
            ),
          },
        ),
      ],
    );
  }
}

class _Match extends StatelessWidget {
  const _Match({required this.channel, required this.isChosen});

  static const height = 56.0;

  final BaseItemDto channel;
  final bool isChosen;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      color: isChosen ? Palette.surfaceRaised : null,
      borderRadius: BorderRadius.circular(Sizes.radius),
    ),
    child: Row(
      spacing: 16,
      children: [
        if (channel.channelLogo case final Artwork logo) ChannelLogo(logo: logo, name: '', size: const Size(76, 40)),
        Expanded(
          child: Text(channel.name ?? '', style: TextStyles.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}
