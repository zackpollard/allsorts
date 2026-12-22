import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../theme.dart';
import 'browse_view.dart';
import 'details_screen.dart';

/// Opens an item the way its kind asks for.
void openItem(BuildContext context, BaseItemDto item) =>
    unawaited(Navigator.of(context).push(screenRoute<void>(_screenFor(item))));

Widget _screenFor(BaseItemDto item) => switch (item.type) {
  _ when item.isContainer => ColoredBox(
    color: Palette.background,
    child: BrowseView(parent: item, title: item.name),
  ),
  _ => DetailsScreen(itemId: item.id!),
};

/// What a library shows under its tab.
Widget tabFor(BaseItemDto view, FocusNode focusNode) => switch (view.collectionType) {
  _ => BrowseView(parent: view, focusNode: focusNode),
};
