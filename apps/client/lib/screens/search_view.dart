import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../components/item_grid.dart';
import '../components/load_view.dart';
import '../components/tv_keyboard.dart';
import '../constants.dart';
import '../i18n.dart';
import '../scope.dart';
import '../theme.dart';
import 'item_menu.dart';
import 'open_item.dart';
import 'text_entry_screen.dart';

/// Results appear beside the keyboard while typing.
class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  late final Library _library = SessionScope.of(context).library;
  final _results = FocusNode();
  String _term = '';
  String _searched = '';
  PagedList<BaseItemDto>? _found;
  Exception? _error;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    _results.dispose();
    super.dispose();
  }

  void _onChanged(String term) {
    setState(() => _term = term);
    _wait?.cancel();
    _wait = Timer(searchDelay, () => unawaited(_search(term)));
  }

  Future<void> _search(String term) async {
    PagedList<BaseItemDto>? found;
    Exception? failure;
    try {
      final items = await _library.search(term);
      found = PagedList(pageSize: searchLimit, load: (_, _) async => (items: items, total: items.length));
      await found.ensure(0);
    } on Exception catch (error) {
      failure = error;
    }
    // An answer to an earlier term may come in last.
    if (mounted && term == _term) {
      setState(() {
        _searched = term.trim();
        _found = found;
        _error = failure;
      });
    }
  }

  bool _goToResults() {
    if ((_found?.total ?? 0) == 0) {
      return false;
    }

    _results.requestFocus();
    return true;
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 98),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 400,
          padding: const EdgeInsetsDirectional.only(start: Sizes.gutter),
          child: Column(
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
            ],
          ),
        ),
        Expanded(child: _resultPanel()),
      ],
    ),
  );

  Widget _resultPanel() {
    if (_error case final Exception error) {
      return Center(child: Text(describeError(error), style: TextStyles.heading));
    }

    if (_searched.isEmpty) {
      return Center(
        child: Text(t('search_hint'), style: TextStyles.heading.copyWith(color: Palette.textMuted)),
      );
    }

    if ((_found?.total ?? 0) == 0) {
      return Center(child: Text(t('search_empty', {'term': _searched}), style: TextStyles.heading));
    }

    return ItemGrid(
      key: ValueKey(_searched),
      items: _found!,
      columns: 4,
      focusNode: _results,
      padding: const EdgeInsetsDirectional.only(start: 60, end: Sizes.gutter),
      onLeave: () {
        widget.focusNode.requestFocus();
        return true;
      },
      onSelect: (item) => openItem(context, item),
      onHold: (item) => unawaited(showItemMenu(context, item)),
    );
  }
}
