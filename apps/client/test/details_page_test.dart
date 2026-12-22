import 'dart:async';

import 'package:client/app.dart';
import 'package:client/components/button_row.dart';
import 'package:client/screens/details/details_heading.dart';
import 'package:client/screens/details/details_page.dart';
import 'package:client/screens/details/story.dart';
import 'package:client/screens/home_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

void main() {
  testWidgets('says how things stand right above the buttons, where the remote passes over it', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    final item = BaseItemDto.of(name: 'Film', overview: 'A story.');

    unawaited(
      Navigator.of(tester.element(find.byType(HomeShell))).push(
        screenRoute<void>(
          DetailsPage(
            backdrop: null,
            heading: (node) => DetailsHeading(item: item, focusNode: node),
            canOpenHeading: true,
            note: const Text('It is on its way.'),
            actions: [RowAction(label: 'Play', onSelect: () {})],
          ),
        ),
      ),
    );
    await ctx.settle();

    final note = tester.getRect(find.text('It is on its way.'));
    expect(note.top, greaterThanOrEqualTo(tester.getRect(find.byType(DetailsHeading)).bottom));
    expect(note.bottom, lessThanOrEqualTo(tester.getRect(find.text('Play')).top));
    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.press([up]);
    expect(tester.widget<Story>(find.byType(Story)).focusNode.hasFocus, isTrue);
    await ctx.press([down]);
    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });
}
