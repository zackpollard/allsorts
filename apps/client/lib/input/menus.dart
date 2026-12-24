import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../components/desk_text.dart';
import '../components/zoom_host.dart';
import '../platform/platform.dart';
import '../scope.dart';
import 'mouse.dart';

/// Does what someone chooses in the menus outside of the window, and says what can be chosen.
class MenuHost extends StatefulWidget {
  const MenuHost({super.key, required this.menus, required this.session, required this.navigator, required this.child});

  final AppMenus menus;

  /// Null while nobody is signed in.
  final Session? session;
  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<MenuHost> createState() => _MenuHostState();
}

class _MenuHostState extends State<MenuHost> {
  static const _places = {MenuChoice.settings: Place.settings, MenuChoice.search: Place.search};
  static const _zooms = {
    MenuChoice.zoomReset: ZoomChange.reset,
    MenuChoice.zoomIn: ZoomChange.larger,
    MenuChoice.zoomOut: ZoomChange.smaller,
  };
  static const _edits = {
    MenuChoice.undo: UndoTextIntent(SelectionChangedCause.toolbar),
    MenuChoice.redo: RedoTextIntent(SelectionChangedCause.toolbar),
    MenuChoice.cut: CopySelectionTextIntent.cut(SelectionChangedCause.toolbar),
    MenuChoice.copy: CopySelectionTextIntent.copy,
    MenuChoice.paste: PasteTextIntent(SelectionChangedCause.toolbar),
    MenuChoice.selectAll: SelectAllTextIntent(SelectionChangedCause.toolbar),
  };

  late final Observable<Marked?>? _marked = Mouse.of(context)?.marked;
  late void Function() _stopChoosing;
  void Function()? _stopMarking;
  void Function()? _stopFollowing;
  TextEditingController? _typed;
  Set<MenuChoice> _offered = const {};

  @override
  void initState() {
    super.initState();
    _stopChoosing = widget.menus.chosen.listen(_onChosen).cancel;
    _stopMarking = _marked?.listen((_) => _offer());
    FocusManager.instance.addListener(_onFocus);
    _follow();
    _onFocus();
  }

  @override
  void didUpdateWidget(MenuHost old) {
    super.didUpdateWidget(old);
    if (old.session != widget.session) {
      _follow();
      _offer();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _typed?.removeListener(_offer);
    _stopFollowing?.call();
    _stopMarking?.call();
    _stopChoosing();
    super.dispose();
  }

  void _follow() {
    _stopFollowing?.call();
    _stopFollowing = widget.session?.player.state.listen((_) => _offer());
  }

  void _onFocus() {
    _typed?.removeListener(_offer);
    _typed = DeskText.inUse?.widget.controller?..addListener(_offer);
    _offer();
  }

  void _offer() {
    final now = {
      ..._zooms.keys,
      // Nothing over a video, which someone is watching.
      if (widget.session case Session(:final player) when !player.hasVideo) ..._places.keys,
      if (DeskText.inUse case final EditableTextState field) ...[
        MenuChoice.undo,
        MenuChoice.redo,
        MenuChoice.paste,
        if (field.cutEnabled) MenuChoice.cut,
        if (field.copyEnabled) MenuChoice.copy,
        if (field.textEditingValue.text.isNotEmpty) MenuChoice.selectAll,
      ],
      if (_marked?.value != null) MenuChoice.copy,
    };
    if (!setEquals(now, _offered)) {
      widget.menus.offer(_offered = now);
    }
  }

  void _onChosen(MenuChoice choice) {
    // It may have changed while the menu was open.
    if (!_offered.contains(choice)) {
      return;
    }

    if (_places[choice] case final Place place) {
      widget.session!.goTo(place, widget.navigator.currentState!);
    } else if (_zooms[choice] case final ZoomChange change) {
      ZoomHost.change(context, change);
    } else if (_marked?.value case final Marked marked when choice == MenuChoice.copy) {
      marked.copy();
    } else {
      _marked?.value?.clear();
      Actions.invoke(FocusManager.instance.primaryFocus!.context!, _edits[choice]!);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
