import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';
import 'artwork_image.dart';

/// The logo of a channel, or its name when it has none.
class ChannelLogo extends StatelessWidget {
  const ChannelLogo({
    super.key,
    required this.logo,
    required this.name,
    required this.size,
    this.alignment = Alignment.center,
    this.style,
  });

  final Artwork? logo;
  final String name;
  final Size size;
  final AlignmentGeometry alignment;

  /// For the name.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final logo = this.logo;
    return SizedBox.fromSize(
      size: size,
      child: logo == null
          ? _name
          : Image(
              image: artworkProvider(context, logo, size.width),
              fit: BoxFit.contain,
              alignment: alignment,
              gaplessPlayback: true,
              semanticLabel: name,
              errorBuilder: (_, _, _) => _name,
            ),
    );
  }

  Widget get _name => Align(
    alignment: alignment,
    child: Text(name, style: style ?? TextStyles.small, maxLines: 2, overflow: TextOverflow.ellipsis),
  );
}
