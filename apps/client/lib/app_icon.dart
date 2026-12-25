// Made by tool/make_icons.py.
import 'dart:ui';

/// The icon of the app in each of its colours, beginning with the ones that it comes with.
enum AppIcon {
  sunset(
    skyTop: Color(0xFF6A2F78),
    skyBottom: Color(0xFFFFA15F),
    largeFin: Color(0xFF421858),
    middleFin: Color(0xFFD8486B),
    smallFin: Color(0xFFFFE0A0),
    frontWave: Color(0xFF2C1648),
    deepWave: Color(0xFF1C0F35),
  ),
  seaGreen(
    skyTop: Color(0xFF16243A),
    skyBottom: Color(0xFF0A0D14),
    largeFin: Color(0xFF1F7F7C),
    middleFin: Color(0xFF46BFB0),
    smallFin: Color(0xFFB6FFF0),
    frontWave: Color(0xFF14545A),
    deepWave: Color(0xFF0D3A42),
  ),
  moonlight(
    skyTop: Color(0xFF18213A),
    skyBottom: Color(0xFF0A0D14),
    largeFin: Color(0xFF3F6FB0),
    middleFin: Color(0xFF8FBDEC),
    smallFin: Color(0xFFF4F8FF),
    frontWave: Color(0xFF1A3157),
    deepWave: Color(0xFF11213D),
  ),
  coralReef(
    skyTop: Color(0xFF0F3B46),
    skyBottom: Color(0xFF0A1F2A),
    largeFin: Color(0xFFF2695C),
    middleFin: Color(0xFFFFA36B),
    smallFin: Color(0xFFFFE2B0),
    frontWave: Color(0xFF127A80),
    deepWave: Color(0xFF0C555E),
  ),
  jellyfinBlue(
    skyTop: Color(0xFF151331),
    skyBottom: Color(0xFF0A0A18),
    largeFin: Color(0xFF7D49B8),
    middleFin: Color(0xFF3D7FE0),
    smallFin: Color(0xFF4FD6F5),
    frontWave: Color(0xFF1C1F56),
    deepWave: Color(0xFF13143C),
  ),
  bright(
    skyTop: Color(0xFF8FF0E0),
    skyBottom: Color(0xFF35B8C4),
    largeFin: Color(0xFF0E4A63),
    middleFin: Color(0xFF1D7F96),
    smallFin: Color(0xFFFFFFFF),
    frontWave: Color(0xFF0D5F76),
    deepWave: Color(0xFF0A4257),
  );

  const AppIcon({
    required this.skyTop,
    required this.skyBottom,
    required this.largeFin,
    required this.middleFin,
    required this.smallFin,
    required this.frontWave,
    required this.deepWave,
  });

  final Color skyTop;
  final Color skyBottom;
  final Color largeFin;
  final Color middleFin;
  final Color smallFin;
  final Color frontWave;
  final Color deepWave;
}

/// The square that the parts of the icon are drawn in, and how round its corners are.
const appIconSize = 512.0;
const appIconCorner = 112.0;

/// The parts of the icon, from the back to the front.
final appIconParts = <(Path, Color Function(AppIcon icon))>[
  (
    Path()
      ..moveTo(78.88, 400)
      ..cubicTo(117.92, 258.48, 222.84, 141.36, 364.36, 102.32)
      ..cubicTo(396.08, 93.78, 415.6, 116.96, 400.96, 143.8)
      ..cubicTo(357.04, 224.32, 371.68, 317.04, 440, 400)
      ..close(),
    (icon) => icon.largeFin,
  ),
  (
    Path()
      ..moveTo(105.6, 400)
      ..cubicTo(134.4, 295.6, 211.8, 209.2, 316.2, 180.4)
      ..cubicTo(339.6, 174.1, 354, 191.2, 343.2, 211)
      ..cubicTo(310.8, 270.4, 321.6, 338.8, 372, 400)
      ..close(),
    (icon) => icon.middleFin,
  ),
  (
    Path()
      ..moveTo(128.32, 400)
      ..cubicTo(146.88, 332.72, 196.76, 277.04, 264.04, 258.48)
      ..cubicTo(279.12, 254.42, 288.4, 265.44, 281.44, 278.2)
      ..cubicTo(260.56, 316.48, 267.52, 360.56, 300, 400)
      ..close(),
    (icon) => icon.smallFin,
  ),
  (
    Path()
      ..moveTo(0, 358)
      ..cubicTo(90, 320, 166, 320, 256, 352)
      ..cubicTo(346, 384, 422, 386, 512, 348)
      ..lineTo(512, 512)
      ..lineTo(0, 512)
      ..close(),
    (icon) => icon.frontWave,
  ),
  (
    Path()
      ..moveTo(0, 426)
      ..cubicTo(90, 388, 166, 388, 256, 420)
      ..cubicTo(346, 452, 422, 454, 512, 416)
      ..lineTo(512, 512)
      ..lineTo(0, 512)
      ..close(),
    (icon) => icon.deepWave,
  ),
];
