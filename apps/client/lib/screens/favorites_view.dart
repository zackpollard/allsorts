import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/room.dart';
import '../i18n.dart';
import '../scope.dart';
import 'shelves_page.dart';

/// Everything someone marked as a favourite, with a row for each kind.
class FavoritesView extends StatelessWidget {
  const FavoritesView({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final Library library = SessionScope.of(context).library;
    return Padding(
      padding: EdgeInsets.only(top: Room.of(context).topBar + 14),
      child: ShelvesPage(
        focusNode: focusNode,
        load: () async => library.browse.getFavorites(),
        emptyMessage: t('favorites_hint'),
      ),
    );
  }
}
