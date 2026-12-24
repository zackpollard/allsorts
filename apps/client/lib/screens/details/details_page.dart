import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/backdrop.dart';
import '../../components/button_row.dart';
import '../../components/quiet_panel.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/section_column.dart';
import '../../components/theme_media.dart';
import '../../input/remote.dart';
import '../../theme.dart';
import 'details_heading.dart';

/// A page about one thing: what it is, what to do with it, and rows of what belongs to it.
/// The remote starts on the buttons.
class DetailsPage extends StatelessWidget {
  const DetailsPage({
    super.key,
    required this.backdrop,
    required this.heading,
    required this.canOpenHeading,
    required this.actions,
    this.note,
    this.onPlay,
    this.choices = const [],
    this.sections = const [],
    this.theme,
  });

  /// What the [card] of something knows, in its place already, until the server has told the rest.
  DetailsPage.of(BaseItemDto card, {Key? key, required Artwork? backdrop, bool keepsTagline = false})
    : this(
        key: key,
        backdrop: backdrop,
        heading: (node) => DetailsHeading(item: card, isWaiting: true, keepsTagline: keepsTagline, focusNode: node),
        canOpenHeading: false,
        actions: null,
      );

  static const _noteHeight = 56.0;
  static const _buttonHeight = 44.0;
  static const _buttonsHeight = 64.0;
  static const _choicesHeight = 54.0;
  static const _space = 18.0;
  static const _peek = 60.0;

  /// How much room a section has that fills the screen by itself.
  static double heightLeft(BuildContext context) => MediaQuery.sizeOf(context).height - _peek;

  final Artwork? backdrop;

  /// As high as [DetailsHeading.heightOf].
  final Widget Function(FocusNode node) heading;

  /// Whether the heading has a story to open.
  final bool canOpenHeading;

  /// How things stand, right above the buttons. Up to two lines.
  final Widget? note;

  /// Null as long as they are not known.
  final List<RowAction>? actions;

  /// For the play key anywhere above the rows. Returns whether it was used.
  final bool Function()? onPlay;

  /// What to settle before playing, in a second row.
  final List<RowAction> choices;
  final List<Section> sections;

  /// Whose song or video goes with the page.
  final BaseItemDto? theme;

  bool _onPress(RemotePress press) => switch (press.key) {
    RemoteKey.play || RemoteKey.playPause when !press.isRepeat => onPlay?.call() ?? false,
    _ => false,
  };

  /// One of the sections above the rows.
  Section _top({
    required String id,
    required double height,
    required SectionBuilder builder,
    bool isAttached = true,
    bool canFocus = true,
  }) => Section(
    id: id,
    height: height,
    isAttached: isAttached,
    canFocus: canFocus,
    builder: (node, {required isAutofocused}) => RemoteArea(
      canFocus: false,
      onPress: _onPress,
      child: builder(node, isAutofocused: isAutofocused),
    ),
  );

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: Stack(
      children: [
        Positioned.fill(child: Backdrop(artwork: backdrop)),
        if (theme case final BaseItemDto theme) Positioned.fill(child: ThemeMedia(item: theme)),
        Positioned.fill(
          child: SectionColumn(
            isLazy: true,
            peek: _peek,
            startId: 'actions',
            sections: [
              _top(
                id: 'heading',
                height: DetailsHeading.heightOf(context),
                isAttached: false,
                canFocus: canOpenHeading,
                builder: (node, {required isAutofocused}) => heading(node),
              ),
              if (note case final Widget note)
                _top(
                  id: 'note',
                  height: _noteHeight * RoomText.growthOf(context),
                  canFocus: false,
                  builder: (_, {required isAutofocused}) => Padding(
                    padding: Room.marginsOf(context),
                    child: Align(alignment: AlignmentDirectional.topStart, child: note),
                  ),
                ),
              _top(
                id: 'actions',
                height: _buttonsHeight * RoomText.growthOf(context) + (choices.isEmpty ? _space : 0),
                builder: (node, {required isAutofocused}) => Padding(
                  padding: Room.marginsOf(context),
                  child: Align(
                    alignment: AlignmentDirectional.topStart,
                    child: switch (actions) {
                      null => SizedBox.square(
                        dimension: _buttonHeight,
                        child: LoadingPanel(focusNode: node),
                      ),
                      final actions => ButtonRow(focusNode: node, isAutofocused: isAutofocused, actions: actions),
                    },
                  ),
                ),
              ),
              if (choices.isNotEmpty)
                _top(
                  id: 'choices',
                  height: _choicesHeight * RoomText.growthOf(context) + _space,
                  builder: (node, {required isAutofocused}) => Padding(
                    padding: Room.marginsOf(context, inset: 20),
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      child: ButtonRow(focusNode: node, isQuiet: true, actions: choices),
                    ),
                  ),
                ),
              ...sections,
            ],
          ),
        ),
      ],
    ),
  );
}
