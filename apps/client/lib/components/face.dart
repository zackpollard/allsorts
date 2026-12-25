import 'package:flutter/widgets.dart';

import '../icons.dart';
import '../theme.dart';
import 'focus_frame.dart';
import 'room_text.dart';
import 'spinner.dart';

/// Someone who can be chosen, with their name below their [picture].
class Face extends StatelessWidget {
  const Face({
    super.key,
    this.size = small,
    required this.name,
    required this.picture,
    required this.isFocused,
    this.detail,
    this.sign,
    this.isLocked = false,
    this.isHere = false,
    this.isBusy = false,
  });

  /// In a row with other things around it.
  static const small = 56.0;

  /// Between a face and what is around it.
  static const _ring = 5.0;
  static const _nameHeight = 20.0;

  /// So many small ones are in sight. The one that is only half there says that there are more.
  static const _most = 5;

  static const _signSize = 32.0;

  /// Of the [picture].
  final double size;
  final String name;
  final String? detail;
  final Widget picture;

  /// Stands at the edge of the picture and says what a press does, where that is not to go in.
  final IconData? sign;

  /// Whether they have a PIN.
  final bool isLocked;

  /// Whether it is who is watching.
  final bool isHere;
  final bool isFocused;

  /// Whether they are on their way in.
  final bool isBusy;

  /// How wide small ones are in a row in so much [room].
  static double widthIn(double room, {required int count}) =>
      (room / (count > _most ? _most - 0.5 : _most)).clamp(small + 2, 96);

  /// How high small ones are.
  static double heightOf(BuildContext context, {required bool hasDetails}) =>
      small + 2 * _ring + 6 + _nameHeight * (hasDetails ? 2 : 1) * RoomText.growthOf(context);

  bool get _isLarge => size > small;

  /// For the name. Small faces are in a row that is as high as [heightOf] says.
  int get _lines => _isLarge ? 2 : 1;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: isHere,
    child: SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size + 2 * _ring,
            height: size + 2 * _ring,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: isHere ? Border.all(color: Palette.accent, width: 2) : null,
            ),
            child: FocusFrame(isFocused: isFocused, radius: size / 2, child: _buildPicture()),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              if (isLocked) const Icon(AppIcons.lock, size: 13, color: Palette.textMuted),
              Flexible(
                child: Text(
                  name,
                  maxLines: _lines,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: (_isLarge ? TextStyles.label : TextStyles.small).copyWith(
                    color: isHere || isFocused ? Palette.text : null,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (detail case final String detail)
            Text(
              detail,
              maxLines: _lines,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyles.small,
            ),
        ],
      ),
    ),
  );

  Widget _buildPicture() => Stack(
    children: [
      picture,
      if (isBusy)
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: const BoxDecoration(color: Palette.scrim, shape: BoxShape.circle),
          child: Spinner(size: size / 3),
        ),
      if (sign case final IconData sign)
        PositionedDirectional(
          end: 0,
          bottom: 0,
          child: Container(
            width: _signSize,
            height: _signSize,
            decoration: BoxDecoration(
              color: Palette.surfaceRaised,
              shape: BoxShape.circle,
              border: Border.all(color: Palette.background, width: 2),
            ),
            child: Icon(sign, size: 18, color: Palette.text),
          ),
        ),
    ],
  );
}
