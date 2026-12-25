import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/desk_field.dart';
import '../components/kept_page.dart';
import '../components/observe.dart';
import '../components/room.dart';
import '../components/section_column.dart';
import '../components/text_input.dart';
import '../components/tv_keyboard.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'screen_corner.dart';
import 'shelves_view.dart';

/// Opens a search of its own that starts inside [library].
void openSearch(BuildContext context, {required BaseItemDto library}) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(_SearchScreen(library: library))));

class _SearchScreen extends StatefulWidget {
  const _SearchScreen({required this.library});

  final BaseItemDto library;

  @override
  State<_SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<_SearchScreen> {
  final _keyboard = FocusNode();

  @override
  void dispose() {
    _keyboard.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: SearchView(focusNode: _keyboard, library: widget.library, top: Room.of(context).titleTop),
  );
}

/// What was found appears while typing: beside the keyboard of a TV, or below the field at a desk. Until then there are
/// earlier searches, and something to pick without typing.
class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.focusNode, this.library, this.top});

  /// Goes to where the words are typed.
  final FocusNode focusNode;

  /// Where to look at first, with the choice to look everywhere.
  final BaseItemDto? library;

  /// Room for whatever is above.
  final double? top;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  /// The buttons beside the field keep some room for theirs.
  static const _widestField = 620.0;

  late final Session _session = SessionScope.of(context);
  late final bool _hasTextInput = ServicesScope.of(context).platform.hasTextInput;
  late final List<void Function()> _stops;
  final _results = FocusNode();
  final _places = FocusNode();
  late Search _search;
  Shelves _offered = Shelves();
  Shelves _found = Shelves();
  final _text = TextEditingController();

  /// What [_found] is about. Empty as long as nothing was searched for.
  String _searched = '';
  Timer? _wait;

  String get _term => _text.text;

  Shelves get _shown => _searched.isEmpty ? _offered : _found;

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.library.revision.listen((_) {
        for (final shelves in [_offered, _found]) {
          shelves.note(_session.library.change);
          KeptPage.whenShown(context, shelves.catchUp);
        }
      }),
      // The row for what the library does not have comes or goes.
      _session.seerr.state.listen((_) => _searched.isEmpty ? null : unawaited(_find(_term))),
    ];
    _lookIn(widget.library);
  }

  @override
  void dispose() {
    _wait?.cancel();
    for (final stop in _stops) {
      stop();
    }
    _offered.dispose();
    _found.dispose();
    _results.dispose();
    _places.dispose();
    _text.dispose();
    super.dispose();
  }

  void _lookIn(BaseItemDto? library) {
    _search = _session.newSearch(library);
    _offered.dispose();
    _offered = Shelves();
    unawaited(_offer(_search));
    if (_searched.isNotEmpty) {
      unawaited(_find(_term));
    }
  }

  Future<void> _offer(Search search) async {
    final rows = await search.getSuggestions();
    if (mounted && search == _search) {
      _offered.show(rows);
    }
  }

  void _onChanged(String term) {
    _wait?.cancel();
    if (term.trim().isEmpty) {
      _forget();
    } else {
      _wait = Timer(searchDelay, () => unawaited(_find(term)));
    }
  }

  void _forget() {
    _found.dispose();
    setState(() {
      _found = Shelves();
      _searched = '';
    });
  }

  Future<void> _find(String term) async {
    final search = _search;
    final rows = await search.find(term.trim());
    // Someone may have typed on, or be looking somewhere else.
    if (mounted && term == _term && search == _search) {
      _found.show(rows);
      setState(() => _searched = term.trim());
    }
  }

  Future<void> _searchAgain(String term) async {
    _wait?.cancel();
    _text.text = term;
    await _find(term);
    // Unless the remote went elsewhere meanwhile.
    if (mounted && _results.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _results.requestFocus() : null);
    }
  }

  void _remember() {
    if (_searched.isNotEmpty) {
      _session.preferences.rememberSearch(_searched);
    }
  }

  /// Enter does not wait for more letters. It leads to what they find once that is there. Until then, what was found for
  /// the letters before may still be on the screen.
  Future<void> _findNow() async {
    _wait?.cancel();
    final term = _term;
    if (term.trim() != _searched) {
      await _find(term);
    }
    if (_searched.isNotEmpty) {
      await _found.answer;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted && term == _term && widget.focusNode.hasFocus) {
      _goToResults();
    }
  }

  /// Stays where it is while there is nothing to go to.
  bool _goToResults() {
    final hasRows = _shown.visible.value?.isNotEmpty ?? false;
    final hasHistory = _searched.isEmpty && _session.preferences.searches.value.isNotEmpty;
    if (hasRows || hasHistory || _shown.failure != null) {
      _results.requestFocus();
    }
    return true;
  }

  bool _onPressAtDesk(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when !_results.hasFocus:
        _goToResults();
      case RemoteKey.up when _results.hasFocus:
        widget.focusNode.requestFocus();
      case RemoteKey.right when widget.focusNode.hasFocus && widget.library != null:
        _places.requestFocus();
      case RemoteKey.left when _places.hasFocus:
        widget.focusNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.left when _results.hasFocus:
        widget.focusNode.requestFocus();
      case RemoteKey.right when _places.hasFocus:
        _goToResults();
      case RemoteKey.down when widget.focusNode.hasFocus && widget.library != null:
        _places.requestFocus();
      case RemoteKey.up when _places.hasFocus:
        widget.focusNode.requestFocus();
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _hasTextInput ? _onPressAtDesk : _onPress,
    child: Padding(
      padding: EdgeInsets.only(top: widget.top ?? Room.of(context).topBar),
      child: _hasTextInput ? _belowField() : _besideKeyboard(),
    ),
  );

  Widget _belowField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: Room.marginsOf(context),
        child: Row(
          spacing: 18,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _widestField),
                child: DeskField(
                  controller: _text,
                  label: t('search'),
                  hint: t('search'),
                  focusNode: widget.focusNode,
                  onChanged: _onChanged,
                  onDone: () => unawaited(_findNow()),
                ),
              ),
            ),
            if (widget.library case final BaseItemDto library) ...[
              Flexible(child: _placeChoice(library)),
              const CornerSpace.besideTitle(),
            ],
          ],
        ),
      ),
      const SizedBox(height: 18),
      Expanded(child: ClipRect(child: _panel())),
    ],
  );

  Widget _besideKeyboard() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 400,
        padding: EdgeInsetsDirectional.only(start: Room.marginsOf(context).start),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 18,
          children: [
            TextInput(
              controller: _text,
              hint: t('search'),
              layout: KeyboardLayout.plain,
              gap: 18,
              focusNode: widget.focusNode,
              onChanged: _onChanged,
              onLeave: _goToResults,
            ),
            if (widget.library case final BaseItemDto library) _placeChoice(library),
          ],
        ),
      ),
      // Rows that were scrolled end beside the keyboard.
      Expanded(child: ClipRect(child: _panel())),
    ],
  );

  Widget _placeChoice(BaseItemDto library) => ButtonRow(
    focusNode: _places,
    isQuiet: true,
    isOpenEnded: true,
    actions: [
      for (final place in [library, null])
        RowAction(
          label: place?.name ?? t('search_everywhere'),
          isOn: place == _search.library,
          onSelect: () => setState(() => _lookIn(place)),
        ),
    ],
  );

  Widget _panel() => Observe(
    _session.preferences.searches,
    builder: (context, searches) => ShelvesView(
      key: ObjectKey(_shown),
      shelves: _shown,
      focusNode: _results,
      isAutofocused: false,
      above: [if (_searched.isEmpty && searches.isNotEmpty) _history(searches)],
      emptyMessage: _searched.isEmpty ? t('search_hint') : t('search_empty', {'term': _searched}),
      onOpen: _remember,
    ),
  );

  Section _history(List<String> searches) => buttonSection(
    context,
    id: 'history',
    title: t('search_history'),
    actions: [
      for (final term in searches) RowAction(label: term, onSelect: () => unawaited(_searchAgain(term))),
      RowAction(
        label: t('search_forget'),
        icon: AppIcons.delete,
        onSelect: () => _session.preferences.searches.value = const [],
      ),
    ],
  );
}
