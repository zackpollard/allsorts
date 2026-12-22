import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Shows what the camera wrote down about a picture, beside it.
Future<void> showPhotoInfo(BuildContext context, BaseItemDto item) => showPanel(
  context,
  title: item.name ?? '',
  builder: (context) => RemoteArea(
    isAutofocused: true,
    onPress: (press) {
      final isDone = press.key == RemoteKey.select && !press.isRepeat;
      if (isDone) {
        Navigator.of(context).pop();
      }
      return isDone;
    },
    child: LoadView(
      load: () => SessionScope.of(context).library.getItem(item.id!),
      builder: (context, photo) => _Facts(photo: photo),
    ),
  ),
);

class _Facts extends StatelessWidget {
  const _Facts({required this.photo});

  final BaseItemDto photo;

  @override
  Widget build(BuildContext context) {
    final facts = [
      (t('photo_taken'), photo.takenAt == null ? null : formatDateTime(photo.takenAt!)),
      (t('photo_album'), photo.album),
      (t('photo_camera'), photo.camera),
      (t('photo_exposure'), photo.exposure),
      (t('photo_size'), photo.pictureSize),
      (t('photo_place'), photo.place),
      (t('photo_tags'), photo.tags.isEmpty ? null : photo.tags.join(', ')),
      (t('photo_software'), photo.software),
      (t('photo_file'), photo.path?.split(RegExp(r'[/\\]')).last),
      (t('photo_note'), photo.overview),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          for (final (label, value) in facts)
            if (value != null && value.trim().isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyles.small),
                  Text(value, style: TextStyles.label, maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
              ),
        ],
      ),
    );
  }
}
