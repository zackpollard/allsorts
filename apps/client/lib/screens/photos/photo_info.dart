import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';

/// Shows what the camera wrote down about a picture, beside it.
Future<void> showPhotoInfo(BuildContext context, BaseItemDto item) => showPanel(
  context,
  title: item.name ?? '',
  builder: (_) => _PhotoInfo(item: item),
);

class _PhotoInfo extends StatefulWidget {
  const _PhotoInfo({required this.item});

  final BaseItemDto item;

  @override
  State<_PhotoInfo> createState() => _PhotoInfoState();
}

class _PhotoInfoState extends State<_PhotoInfo> {
  static const _step = 160.0;

  final _scroll = ScrollController();
  double _target = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.select when !press.isRepeat:
        Navigator.of(context).pop();
      case RemoteKey.up:
        _move(-_step);
      case RemoteKey.down:
        _move(_step);
      case _:
        return false;
    }
    return true;
  }

  /// Presses that come while it still moves count too.
  void _move(double by) {
    if (!_scroll.hasClients) {
      return;
    }

    _target = (_target + by).clamp(0, _scroll.position.maxScrollExtent);
    unawaited(_scroll.animateTo(_target, duration: scrollDuration, curve: Curves.easeOutCubic));
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    isAutofocused: true,
    onPress: _onPress,
    child: LoadView(
      load: () => SessionScope.of(context).library.getItem(widget.item.id!),
      builder: (context, photo) => SingleChildScrollView(
        controller: _scroll,
        child: _Facts(photo: photo),
      ),
    ),
  );
}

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
                  Text(value, style: TextStyles.label),
                ],
              ),
        ],
      ),
    );
  }
}
