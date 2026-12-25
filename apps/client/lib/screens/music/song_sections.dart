import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/room.dart';
import '../../components/row_tools.dart';
import '../../components/section_column.dart';
import '../../components/single_stop.dart';
import '../../input/hands.dart';
import '../../scope.dart';
import 'song_list.dart';

/// Songs as lines of a page that has more than them. All of it scrolls as one, and only what is near the screen is built.
List<Section> songSections(
  BuildContext context, {
  required List<BaseItemDto> songs,
  required ValueChanged<int> onSelect,
  required ValueChanged<int> onHold,
  bool isNumbered = false,
  bool hasArtists = true,
  bool hasAlbums = false,
  Map<int, String> headings = const {},
}) => [
  for (final (index, song) in songs.indexed) ...[
    if (headings[index] case final String heading)
      Section(
        id: 'heading-$index',
        height: SongHeading.heightOf(context),
        canFocus: false,
        builder: (_, {required isAutofocused}) => Padding(
          padding: Room.marginsOf(context, inset: SongRow.inset),
          child: SongHeading(heading),
        ),
      ),
    Section(
      // The same song can be in there twice.
      id: 'song-$index',
      height: SongList.rowHeightOf(context),
      isRow: true,
      builder: (node, {required isAutofocused}) => _SongLine(
        song: song,
        number: isNumbered ? song.indexNumber ?? index + 1 : null,
        hasArtist: hasArtists,
        hasAlbum: hasAlbums,
        focusNode: node,
        onSelect: () => onSelect(index),
        onHold: () => onHold(index),
      ),
    ),
  ],
];

class _SongLine extends StatelessWidget {
  const _SongLine({
    required this.song,
    required this.number,
    required this.hasArtist,
    required this.hasAlbum,
    required this.focusNode,
    required this.onSelect,
    required this.onHold,
  });

  final BaseItemDto song;
  final int? number;
  final bool hasArtist;
  final bool hasAlbum;
  final FocusNode focusNode;
  final VoidCallback onSelect;
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final Session(:music) = session;
    final isTouched = Hands.canTouch(context);
    final line = ObserveWhat(
      [music.song],
      read: () => music.song.value?.id == song.id,
      builder: (context, isPlaying) => SingleStop(
        focusNode: focusNode,
        onSelect: onSelect,
        onHold: onHold,
        // While anything plays, the key belongs to that.
        onPlay: () {
          final isFree = !session.isAnythingOn;
          if (isFree) {
            onSelect();
          }
          return isFree;
        },
        builder: (context, {required isFocused}) => SongRow(
          song: song,
          number: number,
          hasArtist: hasArtist,
          hasAlbum: hasAlbum,
          hasTools: isTouched,
          isFocused: isFocused,
          isPlaying: isPlaying,
        ),
      ),
    );
    return Padding(
      padding: Room.marginsOf(context, inset: SongRow.inset),
      child: isTouched ? RowTools(extent: SongList.rowHeightOf(context), onMore: onHold, child: line) : line,
    );
  }
}
