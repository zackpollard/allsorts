import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/item_card.dart';
import '../../components/load_view.dart';
import '../../components/quiet_panel.dart';
import '../../components/room.dart';
import '../../components/row_list.dart';
import '../../components/row_pull.dart';
import '../../components/setting_list.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../live_tv/live_tv_view.dart';
import '../open_item.dart';
import 'settings_page.dart';

/// All libraries in their order, hidden ones too, each with what can be set about it.
class LibrariesPage extends StatelessWidget {
  const LibrariesPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsPage.of(
    title: t('libraries'),
    child: LoadView(
      load: SessionScope.of(context).arrangement.getLibraries,
      placeholder: const UnderListHead(child: LoadingPanel()),
      onFailure: SettingsPage.showFailure,
      builder: (context, libraries) => libraries.isEmpty
          ? UnderListHead(child: Text(t('library_empty'), style: TextStyles.heading))
          : _LibraryRows(libraries: libraries),
    ),
  );
}

class _LibraryRows extends StatefulWidget {
  const _LibraryRows({required this.libraries});

  final List<BaseItemDto> libraries;

  @override
  State<_LibraryRows> createState() => _LibraryRowsState();
}

class _LibraryRowsState extends State<_LibraryRows> {
  static const _picture = Size(128, 72);

  late final Session _session = SessionScope.of(context);
  late final LibraryArrangement _arrangement = _session.arrangement;
  late final List<void Function()> _stops;
  final _node = FocusNode();
  late List<BaseItemDto> _libraries = widget.libraries;
  int _index = 0;

  /// How it was before one was lifted. Null while none is being moved.
  List<BaseItemDto>? _before;

  bool get _isMoving => _before != null;

  /// Whether a finger has it, which needs no help.
  bool _isPulled = false;

  @override
  void initState() {
    super.initState();
    _stops = [
      _arrangement.listen(_libraries, () => setState(() {})),
      for (final library in _libraries) _startOf(library).listen((_) => setState(() {})),
    ];
  }

  @override
  void dispose() {
    for (final stop in _stops) {
      stop();
    }
    _node.dispose();
    super.dispose();
  }

  Observable<String> _startOf(BaseItemDto library) => _session.profile.custom(LibrarySection.startSettingFor(library));

  void _onMove(int index) => setState(() {
    if (_isMoving) {
      final lifted = _libraries[_index];
      _libraries = [..._libraries]
        ..removeAt(_index)
        ..insert(index, lifted);
    }
    _index = index;
  });

  bool _lift(int index) {
    setState(() {
      _before = _libraries;
      _index = index;
      _isPulled = true;
    });
    return true;
  }

  void _cancel() => setState(() {
    _index = _before!.indexOf(_libraries[_index]);
    _libraries = _before!;
    _before = null;
    _isPulled = false;
  });

  void _drop() {
    _arrangement.saveOrder(_libraries);
    setState(() {
      _before = null;
      _isPulled = false;
    });
  }

  void _onSelect(int index) {
    if (_isMoving) {
      return _drop();
    }

    final library = _libraries[index];
    final rows = _settingsFor(library);
    if (rows.isNotEmpty) {
      openSettings(context, title: library.name ?? '', rows: rows);
    }
  }

  List<SettingRow> _settingsFor(BaseItemDto library) {
    final tabs = describeTabs(library, Room.of(context));
    return [
      if (_session.profile.canChange) ...[
        if (_libraries.length > 1)
          SettingRow(
            label: t('move'),
            icon: AppIcons.move,
            onSelect: (context) {
              Navigator.of(context).pop();
              setState(() => _before = _libraries);
            },
          ),
        SettingRow.flag(_arrangement.isHidden(library), label: t('library_hide'), icon: AppIcons.hidePicture),
        if (hasNews(library))
          SettingRow.flag(_arrangement.isLeftOut(library), label: t('library_leave_out'), icon: AppIcons.home),
      ],
      if (library.collectionType == CollectionType.livetv)
        liveTvStart(context, label: t('library_start'), icon: AppIcons.look)
      else if (tabs.length > 1)
        SettingRow.choice(
          _startOf(library),
          label: t('library_start'),
          icon: AppIcons.look,
          // The first one is written as nothing, as in the official apps.
          choices: ['', ...tabs.keys.skip(1)],
          describe: (id) => tabs[id] ?? tabs.values.first,
        ),
    ];
  }

  String _describe(BaseItemDto library) {
    if (_arrangement.isHidden(library).value) {
      return t('library_hidden');
    }

    final tabs = describeTabs(library, Room.of(context));
    final start = tabs[_startOf(library).value];
    return [
      if (start != null && start != tabs.values.first) t('library_starts_on', {'tab': start}),
      if (_arrangement.isLeftOut(library).value) t('library_left_out'),
    ].join(' · ');
  }

  /// While one is being moved, the rest of the page is out of reach.
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_isMoving,
    onPopInvokedWithResult: (didPop, _) => didPop ? null : _cancel(),
    child: RemoteArea(
      canFocus: false,
      onPress: (_) => _isMoving,
      child: RowList(
        count: _libraries.length,
        index: _index,
        extent: PictureRow.extentOf(context, _picture),
        focusNode: _node,
        isAutofocused: true,
        onMove: _onMove,
        onSelect: _onSelect,
        pull: _session.profile.canChange && _libraries.length > 1
            ? RowPull(
                onLift: _lift,
                onDrop: () => _isMoving ? _drop() : null,
                onCancel: () => mounted && _isMoving ? _cancel() : null,
              )
            : null,
        builder: (context, index, {required isFocused}) => _row(_libraries[index], isFocused: isFocused),
      ),
    ),
  );

  Widget _row(BaseItemDto library, {required bool isFocused}) {
    final isLifted = _isMoving && isFocused;
    final picture = PictureRow.fitPicture(context, _picture);
    return PictureRow(
      picture: ArtworkImage(artwork: library.wide, width: picture.width, icon: iconOf(library)),
      pictureSize: picture,
      title: library.name ?? '',
      detail: isLifted && !_isPulled
          ? t(Hands.areFingers(context) ? 'move_help_fingers' : 'move_help')
          : _describe(library),
      isFocused: isFocused,
      isLifted: isLifted,
    );
  }
}
