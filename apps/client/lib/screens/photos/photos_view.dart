import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/tabbed_view.dart';
import '../../i18n.dart';
import '../../scope.dart';
import 'photo_list.dart';

/// The tabs of such a library, by what a setting remembers them by.
Map<String, String> describePhotoTabs() => {
  'folders': t('folders'),
  'photos': t('photos'),
  'photoalbums': t('albums'),
  'videos': t('videos'),
};

/// A library of photos and home videos.
class PhotosView extends StatelessWidget {
  const PhotosView({super.key, required this.view, required this.focusNode});

  final BaseItemDto view;
  final FocusNode focusNode;

  static const _kinds = {
    'photos': BaseItemKind.photo,
    'photoalbums': BaseItemKind.photoAlbum,
    'videos': BaseItemKind.video,
  };

  @override
  Widget build(BuildContext context) => TabbedView(
    focusNode: focusNode,
    initialId: SessionScope.of(context).profile.custom(LibrarySection.startSettingFor(view)).value,
    tabs: [
      for (final MapEntry(key: id, value: label) in describePhotoTabs().entries)
        ViewTab(
          id: id,
          label: label,
          hasTools: true,
          builder: (node) =>
              PhotoList(parentId: view.id!, kinds: [?_kinds[id]], isRecursive: _kinds[id] != null, focusNode: node),
        ),
    ],
  );
}
