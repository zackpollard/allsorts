import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../app.dart';
import '../../components/button_row.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/spinner.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import '../open_item.dart';
import 'photo_grid.dart';
import 'photo_viewer.dart';

/// Photos, albums and videos of a library or folder, with slideshow, order and favourites above.
class PhotoList extends StatefulWidget {
  const PhotoList({
    super.key,
    required this.parentId,
    this.kinds = const [],
    this.isRecursive = false,
    this.focusNode,
    this.title,
    this.top = 0,
  });

  final String parentId;

  /// Empty for a folder as it is.
  final List<BaseItemKind> kinds;
  final bool isRecursive;

  /// Where focus goes when coming from the navigation above.
  final FocusNode? focusNode;

  /// Shown when this is a screen of its own.
  final String? title;

  /// Room for whatever is above.
  final double top;

  @override
  State<PhotoList> createState() => _PhotoListState();
}

class _PhotoListState extends State<PhotoList> {
  late final Session _session = SessionScope.of(context);
  late final Photos _photos = _session.photos;
  final _ownGridNode = FocusNode();
  final _headerNode = FocusNode();
  late final List<void Function()> _stops;
  void Function()? _stopItems;

  /// Null until the first page is here.
  PagedList<BaseItemDto>? _items;
  Exception? _failure;
  int _index = 0;
  int _attempt = 0;
  bool _isFavoritesOnly = false;

  FocusNode get _gridNode => widget.focusNode ?? _ownGridNode;

  bool get _isVideos => widget.kinds.length == 1 && widget.kinds.single == BaseItemKind.video;

  ItemQuery get _query => _photos.query(
    parentId: widget.parentId,
    kinds: widget.kinds,
    isRecursive: widget.isRecursive,
    isFavoritesOnly: _isFavoritesOnly,
  );

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.library.revision.listen((_) => unawaited(_load())),
      _photos.preferences.order.listen((_) => _startOver()),
    ];
    unawaited(_load());
  }

  @override
  void dispose() {
    _attempt++;
    _stopItems?.call();
    for (final stop in _stops) {
      stop();
    }
    _ownGridNode.dispose();
    _headerNode.dispose();
    super.dispose();
  }

  /// What is on screen stays there until the new list has the part someone is looking at.
  Future<void> _load() async {
    final attempt = ++_attempt;
    final items = _session.library.list(_query);
    await items.ensure(_index);
    if (attempt != _attempt) {
      return;
    }

    if (items.failure case final Exception error) {
      setState(() => _failure = error);
      return;
    }

    _stopItems?.call();
    _stopItems = items.revision.listen((_) => setState(() {}));
    setState(() {
      _items = items;
      _failure = null;
      _index = _index.clamp(0, items.total == 0 ? 0 : items.total! - 1);
    });
  }

  void _startOver() {
    setState(() {
      _items = null;
      _failure = null;
      _index = 0;
    });
    unawaited(_load());
  }

  void _toggleFavorites() {
    _isFavoritesOnly = !_isFavoritesOnly;
    _startOver();
  }

  Future<void> _chooseOrder() async {
    final choice = await showOptions(
      context,
      title: t('sort'),
      selected: _photos.preferences.order.value,
      options: [for (final order in PhotoOrder.values) Option(value: order, label: t('photo_order_${order.name}'))],
    );
    if (choice != null) {
      _photos.preferences.order.value = choice.value;
    }
  }

  void _open(int index) {
    final item = _items![index]!;
    if (item.type == BaseItemKind.photo) {
      unawaited(_look(item, index));
    } else if (item.isPhotoFolder) {
      unawaited(Navigator.of(context).push(screenRoute<void>(PhotoFolderScreen(folder: item))));
    } else {
      openItem(context, item);
    }
  }

  /// The highlight follows to the last picture seen.
  Future<void> _look(BaseItemDto item, int index) async {
    var shown = index;
    await openPhotos(
      context,
      first: item,
      load: () => _photos.reelAt(item, list: _query, guess: index),
      onMove: (steps) => shown = index + steps,
    );
    if (mounted) {
      setState(() => _index = shown.clamp(0, (_items?.total ?? 1) - 1));
    }
  }

  void _startShow({bool isShuffled = false}) => unawaited(
    openPhotos(
      context,
      isRunning: true,
      load: () => _photos.reelOf(
        _query,
        // Folders come first, so the first one tells.
        hasFolders: _items?[0]?.isPhotoFolder ?? false,
        isShuffled: isShuffled,
      ),
    ),
  );

  Future<void> _playVideos({bool isShuffled = false}) async {
    final logger = ServicesScope.of(context).logger;
    try {
      final videos = await _photos.getVideos(_query, isShuffled: isShuffled);
      if (mounted) {
        await _session.player.playAll(videos);
      }
    } on Exception catch (error, stack) {
      logger.error('Could not find the videos', error, stack);
    }
  }

  List<RowAction> _actions() => [
    if (_isVideos) ...[
      RowAction(label: t('play_all'), icon: AppIcons.play, onSelect: () => unawaited(_playVideos())),
      RowAction(label: t('shuffle'), icon: AppIcons.shuffle, onSelect: () => unawaited(_playVideos(isShuffled: true))),
    ] else ...[
      RowAction(label: t('slideshow'), icon: AppIcons.slideshow, onSelect: _startShow),
      RowAction(label: t('shuffle'), icon: AppIcons.shuffle, onSelect: () => _startShow(isShuffled: true)),
    ],
    RowAction(
      label: '${t('sort')}: ${t('photo_order_${_photos.preferences.order.value.name}')}',
      onSelect: () => unawaited(_chooseOrder()),
    ),
    RowAction(
      label: t('favorites'),
      icon: _isFavoritesOnly ? AppIcons.favorite : AppIcons.favoriteBorder,
      isOn: _isFavoritesOnly,
      onSelect: _toggleFavorites,
    ),
  ];

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.up when _gridNode.hasFocus:
        _headerNode.requestFocus();
      case RemoteKey.down when _headerNode.hasFocus:
        _gridNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: widget.top),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sizes.gutter),
          child: Row(
            spacing: 26,
            children: [
              if (widget.title case final String title)
                Flexible(
                  child: Text(title, style: TextStyles.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ButtonRow(focusNode: _headerNode, actions: _actions()),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(child: _content()),
      ],
    ),
  );

  Widget _content() {
    final items = _items;
    if (items == null) {
      return _failure == null
          ? const Center(child: Spinner())
          : ErrorPanel(message: describeError(_failure!), focusNode: _gridNode, onRetry: _startOver);
    }

    if (items.total == 0) {
      // Holds the remote, so that the buttons above can be reached from here.
      return RemoteArea(
        focusNode: _gridNode,
        isAutofocused: true,
        onPress: (_) => false,
        child: Center(
          child: Text(t(_isFavoritesOnly ? 'favorites_empty' : 'library_empty'), style: TextStyles.heading),
        ),
      );
    }

    return PhotoGrid(
      items: items,
      index: _index,
      focusNode: _gridNode,
      onHighlight: (index) => setState(() => _index = index),
      onSelect: _open,
      onHold: (index) => unawaited(showItemMenu(context, items[index]!)),
    );
  }
}

/// A folder or album of photos as a screen of its own.
class PhotoFolderScreen extends StatelessWidget {
  const PhotoFolderScreen({super.key, required this.folder});

  final BaseItemDto folder;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: PhotoList(parentId: folder.id!, title: folder.name, top: Sizes.titleTop),
  );
}
