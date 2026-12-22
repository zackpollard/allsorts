import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../attempt.dart';
import '../settings/settings_page.dart';

/// Opens a page that says who can see a playlist and who can change it.
void openPlaylistSharing(BuildContext context, BaseItemDto playlist) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(PlaylistSharing(playlist: playlist))));

class PlaylistSharing extends StatelessWidget {
  const PlaylistSharing({super.key, required this.playlist});

  final BaseItemDto playlist;

  String get _id => playlist.id!;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        reloadOn: session.library.revision,
        load: () async {
          final access = await session.playlists.getAccess(_id);
          return (access: access, people: access.isOwner ? await session.playlists.getPeople() : const <UserDto>[]);
        },
        builder: (context, loaded) => SettingsPage(
          title: t('playlist_access_title', {'name': playlist.name ?? ''}),
          rows: [
            SettingRow(
              label: t('playlist_everyone'),
              icon: AppIcons.group,
              detail: () => _describe(loaded.access.isPublic ? PlaylistRight.view : PlaylistRight.none),
              onSelect: (context) =>
                  attempt(context, () => session.playlists.setPublic(_id, isPublic: !loaded.access.isPublic)),
            ),
            for (final person in loaded.people) _personRow(person, loaded.access, session.playlists),
          ],
        ),
      ),
    );
  }

  SettingRow _personRow(UserDto person, PlaylistAccess access, Playlists playlists) {
    // What everyone can see, this person can too.
    final choices = access.isPublic ? const [PlaylistRight.view, PlaylistRight.edit] : PlaylistRight.values;
    final own = access.rightOf(person.id!);
    final right = choices.contains(own) ? own : PlaylistRight.view;
    return SettingRow(
      label: person.name ?? '',
      icon: AppIcons.person,
      detail: () => _describe(right),
      onSelect: (context) async {
        final choice = await showOptions(
          context,
          title: person.name ?? '',
          selected: right,
          options: [for (final choice in choices) Option(value: choice, label: _describe(choice))],
        );
        if (choice != null && choice.value != right && context.mounted) {
          await attempt(context, () => playlists.share(_id, userId: person.id!, right: choice.value));
        }
      },
    );
  }
}

String _describe(PlaylistRight right) => switch (right) {
  PlaylistRight.none => t('right_none'),
  PlaylistRight.view => t('right_view'),
  PlaylistRight.edit => t('right_edit'),
};
