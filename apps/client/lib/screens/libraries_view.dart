import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/item_card.dart';
import '../components/kept_page.dart';
import '../components/observe.dart';
import '../components/option_menu.dart';
import '../components/picture_card.dart';
import '../components/pressable.dart';
import '../components/pull_to_load.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/section_column.dart';
import '../components/single_stop.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../input/tab_stops.dart';
import '../scope.dart';
import '../theme.dart';
import 'downloads/here_link.dart';
import 'favorites_view.dart';
import 'item_menu.dart';
import 'open_item.dart';
import 'requests/discover_view.dart';

/// Asks which of these libraries has a place of its own in the bar.
Future<void> chooseThirdPlace(BuildContext context, List<BaseItemDto> views) async {
  final Session(:home, :preferences) = SessionScope.of(context);
  final chosen = await _choose(context, views, title: t('bar_library'), selected: home.thirdPlaceIn(views)?.id);
  if (chosen != null) {
    preferences.thirdPlace.value = chosen;
  }
}

/// Asks for another of these libraries than the one that is [open]. Null when it stays that one.
Future<String?> chooseLibrary(BuildContext context, List<BaseItemDto> views, {required String? open}) async {
  final chosen = await _choose(context, views, title: t('libraries'), selected: open);
  return chosen == open ? null : chosen;
}

Future<String?> _choose(
  BuildContext context,
  List<BaseItemDto> views, {
  required String title,
  required String? selected,
}) async => (await showOptions(
  context,
  title: title,
  selected: selected,
  options: [for (final view in views) Option(value: view.id, label: view.name ?? '', icon: iconOf(view))],
))?.value;

/// Where a small screen has all the places that its bar has no room for.
class LibrariesView extends StatefulWidget {
  const LibrariesView({super.key, required this.views, required this.focusNode});

  final List<BaseItemDto> views;
  final FocusNode focusNode;

  @override
  State<LibrariesView> createState() => _LibrariesViewState();
}

class _LibrariesViewState extends State<LibrariesView> {
  static const _rowGap = 6.0;

  late final Session _session = SessionScope.of(context);

  /// How much is in each library, by its ID. They come after everything else.
  final _counts = <String, int>{};

  @override
  void initState() {
    super.initState();
    unawaited(_countAll());
  }

  @override
  void didUpdateWidget(LibrariesView old) {
    super.didUpdateWidget(old);
    if (old.views != widget.views) {
      KeptPage.whenShown(context, _countAll);
    }
  }

  Future<void> _countAll() => Future.wait([for (final view in widget.views) _count(view)]);

  Future<void> _count(BaseItemDto view) async {
    final logger = ServicesScope.of(context).logger;
    try {
      final count = await _session.library.count(view);
      if (count != null && mounted) {
        setState(() => _counts[view.id!] = count);
      }
    } on Exception catch (error) {
      logger.debug('A library was not counted: $error');
    }
  }

  /// Also those that have come since.
  Future<void> _renew() async {
    _session.home.viewsRevision.value++;
    await _countAll();
  }

  Caption _caption(BaseItemDto view) {
    final count = _counts[view.id];
    final detail = switch (view.collectionType) {
      _ when count == null => null,
      CollectionType.music => plural('album_count', count),
      _ => formatNumber(count),
    };
    return (title: view.name ?? '', detail: detail);
  }

  /// At least two side by side, because one would fill the smallest phones.
  ({int columns, Size card}) _gridOn(BuildContext context) {
    final room = Room.of(context);
    final width = MediaQuery.sizeOf(context).width - Room.marginsOf(context).horizontal + room.cardGap;
    final columns = max(2, (width / (room.wide.width + room.cardGap)).round());
    return (columns: columns, card: room.wide * ((width / columns - room.cardGap) / room.wide.width));
  }

  void _openPlace(String title, Widget Function(FocusNode node) builder) =>
      unawaited(Navigator.of(context).push(screenRoute<void>(PlaceScreen(title: title, builder: builder))));

  @override
  Widget build(BuildContext context) => PullToLoad(
    onLoad: _renew,
    child: ObserveAll(
      [_session.seerr.state, _session.requests.waiting, ?ServicesScope.of(context).downloads?.revision],
      builder: (context) {
        final (:columns, :card) = _gridOn(context);
        return SectionColumn(
          firstNode: widget.focusNode,
          isAutofocused: false,
          sections: [
            Section.flowing(id: 'title', canFocus: false, builder: (_, {required isAutofocused}) => const _Title()),
            if (_session.here case final PersonDownloads here when here.hasAny) hereLink(context, here),
            for (var i = 0; i < widget.views.length; i += columns)
              Section(
                id: i,
                height: card.height + PictureCard.labelHeightOf(context) + _rowGap,
                isRow: true,
                builder: (node, {required isAutofocused}) => _Line(
                  views: widget.views.skip(i).take(columns).toList(),
                  card: card,
                  caption: _caption,
                  focusNode: node,
                ),
              ),
            _link(
              t('favorites'),
              icon: AppIcons.favorite,
              onSelect: () => _openPlace(t('favorites'), (node) => FavoritesView(focusNode: node)),
            ),
            if (SeerrState.connected.contains(_session.seerr.state.value))
              _link(
                t('discover'),
                icon: AppIcons.requests,
                detail: switch (_session.requests.waiting.value) {
                  0 => null,
                  final count => plural('requests_waiting', count),
                },
                onSelect: () => _openPlace(t('discover'), (node) => DiscoverView(focusNode: node)),
              ),
          ],
        );
      },
    ),
  );

  Section _link(String label, {required IconData icon, String? detail, required VoidCallback onSelect}) => Section(
    id: label,
    height: OptionList.defaultRowHeight * RoomText.growthOf(context),
    builder: (node, {required isAutofocused}) =>
        _Link(label: label, icon: icon, detail: detail, focusNode: node, onSelect: onSelect),
  );
}

class _Title extends StatelessWidget {
  const _Title();

  @override
  Widget build(BuildContext context) => Padding(
    padding: Room.marginsOf(context).add(const EdgeInsets.symmetric(vertical: 14)),
    child: Text(t('libraries'), style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
}

/// Libraries side by side, as one stop for the keys.
class _Line extends StatefulWidget {
  const _Line({required this.views, required this.card, required this.caption, required this.focusNode});

  final List<BaseItemDto> views;
  final Size card;
  final Captioner caption;
  final FocusNode focusNode;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  int _index = 0;
  bool _hasFocus = false;

  @override
  void didUpdateWidget(_Line old) {
    super.didUpdateWidget(old);
    _index = min(_index, widget.views.length - 1);
  }

  void _highlight(int index) => setState(() => _index = index);

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _index > 0:
        _highlight(_index - 1);
      case RemoteKey.right when _index < widget.views.length - 1:
        _highlight(_index + 1);
      case RemoteKey.select:
        if (!press.isRepeat) {
          openItem(context, widget.views[_index]);
        }
      case _:
        return false;
    }
    return true;
  }

  bool _onTab(TabPress press) {
    final next = press.from(_index, count: widget.views.length);
    if (next != null) {
      _highlight(next);
    }
    return next != null;
  }

  void _hold(BaseItemDto view) => unawaited(showItemMenu(context, view));

  @override
  Widget build(BuildContext context) => RemoteArea(
    focusNode: widget.focusNode,
    onPress: _onPress,
    onTab: _onTab,
    onHold: () => _hold(widget.views[_index]),
    onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
    child: Padding(
      padding: Room.marginsOf(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Room.of(context).cardGap,
        children: [
          for (final (index, view) in widget.views.indexed)
            Pressable(
              onHighlight: ({required isPointed}) => _highlight(index),
              onPress: () => openItem(context, view),
              onHold: () => _hold(view),
              child: ItemCard(
                item: view,
                shape: CardShape.wide,
                size: widget.card,
                isFocused: _hasFocus && index == _index,
                caption: widget.caption,
              ),
            ),
        ],
      ),
    ),
  );
}

/// The way to a page, as wide as the page.
class _Link extends StatelessWidget {
  const _Link({
    required this.label,
    required this.icon,
    required this.detail,
    required this.focusNode,
    required this.onSelect,
  });

  final String label;
  final IconData icon;
  final String? detail;
  final FocusNode focusNode;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) => SingleStop(
    focusNode: focusNode,
    onSelect: onSelect,
    builder: (context, {required isFocused}) => Padding(
      // What is in the row is in line with the pictures above it.
      padding: Room.marginsOf(context, inset: OptionRow.inset),
      child: Stack(
        alignment: AlignmentDirectional.centerEnd,
        children: [
          OptionRow(
            option: Option(value: null, label: label, detail: detail, icon: icon),
            isFocused: isFocused,
            isSelected: false,
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: OptionRow.inset),
            child: Icon(AppIcons.chevron, size: 22, color: isFocused ? Palette.onFocus : Palette.textMuted),
          ),
        ],
      ),
    ),
  );
}
