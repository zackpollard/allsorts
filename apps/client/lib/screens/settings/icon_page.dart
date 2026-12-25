import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../app.dart';
import '../../app_icon.dart';
import '../../components/app_sign.dart';
import '../../components/edges.dart';
import '../../components/face_grid.dart';
import '../../components/focus_frame.dart';
import '../../components/lower_edge.dart';
import '../../components/observe.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/setting_list.dart';
import '../../components/toasts.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../platform/platform.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'settings_page.dart';

String _describe(AppIcon icon) => t('app_icon_${keyOf(icon)}');

/// Leads to the page with the icons, and shows the present one.
SettingRow iconRow(IconChoice choice) => SettingRow(
  label: t('app_icon'),
  picture: Observe(
    choice.icon,
    builder: (context, icon) => AppSign(icon: icon ?? AppIcon.values.first, size: _smallSign),
  ),
  setting: choice.icon,
  detail: () => switch (choice.icon.value) {
    final AppIcon icon => _describe(icon),
    null => '',
  },
  onSelect: (context) => unawaited(Navigator.of(context).push(screenRoute<void>(IconPage(choice: choice)))),
);

/// As large as the icons of other rows.
const _smallSign = 24.0;

/// All icons that the app can have on this device, large and by name. A press is all it takes.
class IconPage extends StatelessWidget {
  const IconPage({super.key, required this.choice});

  final IconChoice choice;

  static const _smallest = 56.0;
  static const _largest = 168.0;

  /// As large as they can be with all of them in sight, in lines of the same length that have room for their names. A page
  /// without the room for that scrolls.
  static FaceForm _measure(Size room, {required Size name}) {
    final count = AppIcon.values.length;
    FaceForm fit(int perLine) {
      final width = FaceGrid.widthIn(room.width, perLine: perLine);
      final height = FaceGrid.widthIn(room.height, perLine: count ~/ perLine);
      final size = min(min(width, height - name.height) - _IconFace.around, _largest);
      return (size: size, width: min(width, max(size + _IconFace.around, name.width)), perLine: perLine);
    }

    final (:size, :width, :perLine) = [
      for (var perLine = 2; perLine <= count; perLine++)
        if (count % perLine == 0 && (perLine == 2 || FaceGrid.widthIn(room.width, perLine: perLine) >= name.width))
          fit(perLine),
    ].reduce((best, next) => next.size >= best.size ? next : best);
    return (size: max(size, _smallest), width: width, perLine: perLine);
  }

  /// The last names stay clear of where the page goes out.
  static double _lowerOf(BuildContext context) {
    final lower = WithinEdges.lowerOf(context);
    return lower == 0 ? 12 : lower + LowerEdge.fade;
  }

  Future<void> _choose(BuildContext context, AppIcon icon) async {
    if (icon == choice.icon.value) {
      return;
    }

    final toasts = ServicesScope.of(context).toasts;
    if (!await choice.choose(icon)) {
      toasts.show(Toast(t('app_icon_failed'), icon: AppIcons.error, subject: 'icon'));
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPage.of(
    title: t('app_icon'),
    text: t(choice.isPassing ? 'app_icon_while_open' : 'app_icon_everywhere'),
    child: Observe(
      choice.icon,
      builder: (context, present) => CustomScrollView(
        slivers: [
          if (ListHead.of(context) case final Widget head) SliverToBoxAdapter(child: head),
          SliverLayoutBuilder(
            builder: (context, room) => SliverPadding(
              padding: EdgeInsets.only(bottom: _lowerOf(context)),
              sliver: SliverToBoxAdapter(
                child: FaceGrid(
                  count: AppIcon.values.length,
                  form: _measure(
                    Size(
                      room.crossAxisExtent,
                      room.viewportMainAxisExtent - room.precedingScrollExtent - _lowerOf(context),
                    ),
                    name: _IconFace.nameSizeIn(context),
                  ),
                  initialIndex: present?.index ?? 0,
                  isAutofocused: true,
                  onSelect: (index) => unawaited(_choose(context, AppIcon.values[index])),
                  builder: (index, {required size, required isFocused}) => _IconFace(
                    icon: AppIcon.values[index],
                    size: size,
                    isPresent: AppIcon.values[index] == present,
                    isFocused: isFocused,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _IconFace extends StatelessWidget {
  const _IconFace({required this.icon, required this.size, required this.isPresent, required this.isFocused});

  static const _ring = 8.0;
  static const _air = 8.0;
  static const _tick = 24.0;

  /// What it takes beside the picture.
  static const around = 2 * _ring;

  final AppIcon icon;
  final double size;
  final bool isPresent;
  final bool isFocused;

  /// Large words have no room beside each other.
  static int _linesIn(BuildContext context) => RoomText.isLarge(context) ? 2 : 1;

  /// What the longest name takes, with the air above it.
  static Size nameSizeIn(BuildContext context) {
    final lines = _linesIn(context);
    final sizes = [
      for (final icon in AppIcon.values)
        measureText(
          _describe(icon),
          TextStyles.label,
          context,
          (text) => Size(lines == 1 ? text.maxIntrinsicWidth : text.minIntrinsicWidth, text.preferredLineHeight),
        ),
    ];
    return Size(sizes.map((size) => size.width).reduce(max).ceilToDouble(), _air + sizes.first.height * lines);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isPresent,
    inMutuallyExclusiveGroup: true,
    child: Column(
      children: [
        Stack(
          alignment: Alignment.bottomRight,
          children: [
            Container(
              padding: const EdgeInsets.all(_ring),
              decoration: isPresent
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(AppSign.radiusAt(size) + _ring),
                      border: Border.all(color: Palette.accent, width: 2),
                    )
                  : null,
              child: FocusFrame(
                isFocused: isFocused,
                radius: AppSign.radiusAt(size),
                child: AppSign(icon: icon, size: size),
              ),
            ),
            if (isPresent)
              const DecoratedBox(
                decoration: BoxDecoration(color: Palette.accent, shape: BoxShape.circle),
                child: Icon(AppIcons.check, size: _tick, color: Palette.background),
              ),
          ],
        ),
        const SizedBox(height: _air),
        Text(
          _describe(icon),
          maxLines: _linesIn(context),
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyles.label.copyWith(color: isPresent || isFocused ? null : Palette.textMuted),
        ),
      ],
    ),
  );
}
