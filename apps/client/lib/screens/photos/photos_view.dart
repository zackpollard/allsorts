import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/tabbed_view.dart';
import '../../i18n.dart';
import '../../scope.dart';
import 'photo_list.dart';

/// A library of photos and home videos.
class PhotosView extends StatelessWidget {
  const PhotosView({super.key, required this.view, required this.focusNode});

  final BaseItemDto view;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) => TabbedView(
    focusNode: focusNode,
    initialId: SessionScope.of(context).profile.custom('landing-${view.id}').value,
    tabs: [
      ViewTab(
        id: 'folders',
        label: t('folders'),
        builder: (node) => PhotoList(parentId: view.id!, focusNode: node),
      ),
      for (final (id, label, kind) in [
        ('photos', t('photos'), BaseItemKind.photo),
        ('photoalbums', t('albums'), BaseItemKind.photoAlbum),
        ('videos', t('videos'), BaseItemKind.video),
      ])
        ViewTab(
          id: id,
          label: label,
          builder: (node) => PhotoList(parentId: view.id!, kinds: [kind], isRecursive: true, focusNode: node),
        ),
    ],
  );
}
