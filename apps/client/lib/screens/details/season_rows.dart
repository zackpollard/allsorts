import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/load_view.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/row_list.dart';
import '../../components/section_column.dart';
import '../../components/single_stop.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../play_item.dart';
import 'episode_row.dart';
import 'season_episodes.dart';

/// The episodes of one season under each other, as sections of the page about their series. Of a long season it shows
/// those around the one to watch, and the others when someone asks for them.
class SeasonRows extends StatefulWidget {
  const SeasonRows({
    super.key,
    required this.seriesId,
    required this.seasonId,
    required this.currentId,
    required this.lastPlayed,
    required this.place,
    required this.isShown,
    required this.onSelect,
    required this.builder,
  });

  final String seriesId;
  final String seasonId;
  final String? currentId;

  /// What was played while the page was open.
  final LastPlayed? lastPlayed;

  /// The episode someone is at, also in the other form of the page.
  final RowPlace place;

  /// Whether the page has them now. While a phone lies on its side it has not, and what is here stays for when it is
  /// turned back.
  final bool isShown;
  final ValueChanged<BaseItemDto> onSelect;

  /// Builds the page with them, and without them while they are not [isShown].
  final Widget Function(BuildContext context, List<Section>? episodes) builder;

  @override
  State<SeasonRows> createState() => _SeasonRowsState();
}

class _SeasonRowsState extends State<SeasonRows> {
  /// So many hold the place of those that are on their way.
  static const _expected = 4;
  static const _lineHeight = 48.0;
  static const _failureHeight = 230.0;

  /// Before what comes after them.
  static const _end = 14.0;

  late final Library _library = SessionScope.of(context).library;

  /// Where the page began in each season. It stays there, so nothing goes away while someone looks at it.
  final _beginnings = <String, int>{};

  /// The seasons whose earlier or later episodes someone wanted to see too.
  final _withEarlier = <String>{};
  final _withLater = <String>{};
  bool _wasShown = false;

  @override
  Widget build(BuildContext context) {
    _wasShown = _wasShown || widget.isShown;
    return _wasShown ? _buildLoaded() : widget.builder(context, null);
  }

  Widget _buildLoaded() => LoadView(
    about: widget.seasonId,
    load: () => _library.getEpisodes(seriesId: widget.seriesId, seasonId: widget.seasonId),
    reloadOn: _library.revision,
    update: (episodes) => [...episodes.map(_library.change.applyTo)],
    isPulled: false,
    placeholder: _buildPage([
      for (var index = 0; index < _expected; index++)
        _row(
          index,
          onSelect: () {},
          builder: ({required isFocused}) => EmptyRow(isFocused: isFocused),
        ),
    ]),
    onFailure: (_, error, retry) => _buildPage([
      Section(
        id: 'episodes-failure',
        height: _failureHeight * RoomText.growthOf(context),
        builder: (node, {required isAutofocused}) => ErrorPanel.of(error, focusNode: node, onRetry: retry),
      ),
    ]),
    builder: (_, episodes) => _buildPage(_rowsOf(episodes)),
  );

  Widget _buildPage(List<Section> episodes) => widget.builder(context, widget.isShown ? episodes : null);

  List<Section> _rowsOf(List<BaseItemDto> episodes) {
    if (episodes.isEmpty) {
      return [_line('episodes-none', t('library_empty'), onSelect: null)];
    }

    final (:first, :end) = _findFold(episodes);
    return [
      if (first > 0) _line('episodes-before', plural('earlier_episodes', first), onSelect: () => _unfold(_withEarlier)),
      for (var index = first; index < end; index++) _episode(index, episodes[index]),
      if (end < episodes.length)
        _line('episodes-after', plural('more_episodes', episodes.length - end), onSelect: () => _unfold(_withLater)),
      Section(
        id: 'episodes-end',
        height: _end,
        canFocus: false,
        builder: (_, {required isAutofocused}) => const SizedBox(),
      ),
    ];
  }

  ({int first, int end}) _findFold(List<BaseItemDto> episodes) {
    final current = min(
      widget.place.line ?? findCurrent(episodes, currentId: widget.currentId, lastPlayed: widget.lastPlayed),
      episodes.length - 1,
    );
    final fold = _foldAt(_beginnings[widget.seasonId] ??= current, episodes.length);
    return current >= fold.first && current < fold.end
        ? fold
        : _foldAt(_beginnings[widget.seasonId] = current, episodes.length);
  }

  ({int first, int end}) _foldAt(int beginning, int count) {
    final fold = foldAround(beginning, count: count);
    return (
      first: _withEarlier.contains(widget.seasonId) ? 0 : fold.first,
      end: _withLater.contains(widget.seasonId) ? count : fold.end,
    );
  }

  void _unfold(Set<String> seasons) => setState(() => seasons.add(widget.seasonId));

  Section _episode(int index, BaseItemDto episode) => _row(
    index,
    place: widget.place,
    onSelect: () => widget.onSelect(episode),
    onHold: () => unawaited(showItemMenu(context, episode, pageId: widget.seriesId)),
    onPlay: () => playWithKey(context, episode),
    builder: ({required isFocused}) => EpisodeRow(episode: episode, isFocused: isFocused),
  );

  /// They go by their place, so whoever is on one stays there while they come and when they are of another season.
  Section _row(
    int index, {
    RowPlace? place,
    required VoidCallback onSelect,
    VoidCallback? onHold,
    bool Function()? onPlay,
    required Widget Function({required bool isFocused}) builder,
  }) => Section(
    id: 'episode-$index',
    height: EpisodeRow.extentOf(context) * RoomText.growthOf(context),
    isRow: true,
    place: place,
    line: index,
    builder: (node, {required isAutofocused}) => Padding(
      padding: Room.marginsOf(context, inset: PictureRow.inset),
      child: SingleStop(
        focusNode: node,
        onSelect: onSelect,
        onHold: onHold,
        onPlay: onPlay,
        builder: (context, {required isFocused}) => builder(isFocused: isFocused),
      ),
    ),
  );

  /// Stands for those that are not shown.
  Section _line(String id, String text, {required VoidCallback? onSelect}) => Section(
    id: id,
    height: _lineHeight * RoomText.growthOf(context),
    isRow: true,
    canFocus: onSelect != null,
    builder: (node, {required isAutofocused}) => onSelect == null
        ? Padding(
            padding: Room.marginsOf(context),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(text, style: TextStyles.small),
            ),
          )
        : SingleStop(
            focusNode: node,
            onSelect: onSelect,
            builder: (context, {required isFocused}) => Container(
              padding: Room.marginsOf(context),
              alignment: AlignmentDirectional.centerStart,
              color: isFocused ? Palette.focus : Palette.clear,
              child: Text(
                text,
                style: TextStyles.label.copyWith(color: isFocused ? Palette.onFocus : Palette.accent),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
  );
}
