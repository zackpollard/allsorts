import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../../components/artwork_image.dart';
import '../../components/option_menu.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';

// What someone can choose about videos and audiobooks alike.

Future<void> chooseChapter(BuildContext context) async {
  final Session(:player) = SessionScope.of(context);
  final chapters = player.chapters.value;
  final hasPictures = chapters.any((chapter) => chapter.picture != null);
  const picture = Size(120, 68);
  final choice = await showOptions(
    context,
    title: t('chapters'),
    rowHeight: hasPictures ? 84 : OptionList.defaultRowHeight,
    selected: chapters.indexAt(player.playback.position.value),
    options: [
      for (final (index, chapter) in chapters.indexed)
        Option(
          value: index,
          label: chapter.name,
          detail: formatClock(chapter.start),
          picture: hasPictures
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(Sizes.radius / 2),
                  child: SizedBox.fromSize(
                    size: picture,
                    child: ArtworkImage(artwork: chapter.picture, width: picture.width, icon: AppIcons.movie),
                  ),
                )
              : null,
        ),
    ],
  );
  if (choice != null) {
    await player.seekTo(chapters[choice.value].start);
  }
}

bool canChooseSpeed(BuildContext context) =>
    ServicesScope.of(context).platform.capabilities.speeds.length > 1 && SessionScope.of(context).player.canSetSpeed;

Future<void> chooseSpeed(BuildContext context) async {
  final Session(:player) = SessionScope.of(context);
  final choice = await showOptions(
    context,
    title: t('speed'),
    selected: player.playback.state.value.speed,
    options: [
      for (final speed in ServicesScope.of(context).platform.capabilities.speeds)
        Option(value: speed, label: describeSpeed(speed)),
    ],
  );
  if (choice != null) {
    unawaited(player.setSpeed(choice.value));
  }
}

String describeSpeed(double speed) => speed == 1 ? t('speed_normal') : '${formatShort(speed, decimals: 2)}×';
