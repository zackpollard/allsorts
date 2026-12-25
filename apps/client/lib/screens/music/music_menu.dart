import 'package:flutter/widgets.dart';

import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../attempt.dart';
import '../item_menu.dart';
import '../text_entry_screen.dart';

/// What can be done with all of the queue. Nothing while it is one song.
List<ItemAction> wholeQueueActions(BuildContext context) => [
  if (clearQueueAction(context) case final ItemAction clear) ...[
    ItemAction(
      label: t('queue_save'),
      word: t('save'),
      icon: AppIcons.playlistAdd,
      onSelect: () => _saveQueue(context),
    ),
    clear,
  ],
];

ItemAction? clearQueueAction(BuildContext context) {
  final queue = SessionScope.of(context).player.queue;
  return queue.state.value.entries.length < 2
      ? null
      : ItemAction(label: t('queue_clear'), word: t('clear'), icon: AppIcons.delete, onSelect: queue.keepCurrent);
}

Future<void> _saveQueue(BuildContext context) async {
  final session = SessionScope.of(context);
  // The queue can come to its end while someone types, and takes its screen with it.
  final app = Navigator.of(context).context;
  final songs = [for (final entry in session.player.queue.state.value.entries) entry.item.id!];
  final name = (await enterText(context, title: t('playlist_name')))?.trim();
  if (name != null && name.isNotEmpty && app.mounted) {
    await attempt(app, () => session.playlists.create(name, itemIds: songs), done: t('added_to', {'name': name}));
  }
}
