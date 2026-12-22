import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/button_row.dart';
import '../components/observe.dart';
import '../components/section_column.dart';
import '../components/tv_keyboard.dart';
import '../constants.dart';
import '../i18n.dart';
import '../icons.dart';
import '../input/remote.dart';
import '../scope.dart';
import '../theme.dart';
import 'shelves_view.dart';
import 'text_entry_screen.dart';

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
    child: SearchView(focusNode: _keyboard, library: widget.library, top: Sizes.titleTop),
  );
}

/// What was found appears beside the keyboard while typing. Until then there are earlier searches, and
/// something to pick without typing.
class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.focusNode, this.library, this.top = Sizes.topBar});

  /// The keyboard takes it.
  final FocusNode focusNode;

  /// Where to look at first, with the choice to look everywhere.
  final BaseItemDto? library;

  /// Room for whatever is above.
  final double top;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final Session _session = SessionScope.of(context);
  late final List<void Function()> _stops;
  final _results = FocusNode();
  final _places = FocusNode();
  late Search _search;
  Shelves _offered = Shelves();
  Shelves _found = Shelves();
  String _term = '';

  /// What [_found] is about. Empty as long as nothing was searched for.
  String _searched = '';
  Timer? _wait;

  Shelves get _shown => _searched.isEmpty ? _offered : _found;

  @override
  void initState() {
    super.initState();
    _stops = [
      _session.library.revision.listen((_) {
        unawaited(_offered.refresh(_session.library.change));
        unawaited(_found.refresh(_session.library.change));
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
    setState(() => _term = term);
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
    setState(() => _term = term);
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

  /// Stays on the keyboard while there is nothing to go to.
  bool _goToResults() {
    final hasRows = _shown.visible.value?.isNotEmpty ?? false;
    final hasHistory = _searched.isEmpty && _session.preferences.searches.value.isNotEmpty;
    if (hasRows || hasHistory || _shown.failure != null) {
      _results.requestFocus();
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
    onPress: _onPress,
    child: Padding(
      padding: EdgeInsets.only(top: widget.top),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 400,
            padding: const EdgeInsetsDirectional.only(start: Sizes.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 18,
              children: [
                TextFieldView(value: _term, hint: t('search')),
                TvKeyboard(
                  layout: KeyboardLayout.plain,
                  focusNode: widget.focusNode,
                  onType: (text) => _onChanged(_term + text),
                  onErase: () => _onChanged(_term.characters.skipLast(1).string),
                  onLeave: _goToResults,
                ),
                if (widget.library case final BaseItemDto library) _placeChoice(library),
              ],
            ),
          ),
          // Rows that were scrolled end beside the keyboard.
          Expanded(child: ClipRect(child: _panel())),
        ],
      ),
    ),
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
