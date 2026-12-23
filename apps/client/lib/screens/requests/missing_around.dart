import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/section_column.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../details/related_sections.dart';
import 'quiet_load.dart';
import 'request_texts.dart';

/// Hands [builder] what is not in the library around [item], once [isReady]. Until that is known, and when it cannot be
/// had, it is an empty list.
class MissingAround extends StatelessWidget {
  const MissingAround({super.key, required this.item, required this.builder, this.isReady = true});

  final BaseItemDto item;
  final bool isReady;
  final Widget Function(BuildContext context, List<BaseItemDto> missing) builder;

  @override
  Widget build(BuildContext context) => QuietLoad(
    isReady: isReady,
    load: () => SessionScope.of(context).requests.getMissingAround(item),
    builder: (context, missing, _) => builder(context, missing ?? const []),
  );
}

/// The row of what is not in the library, which follows how it stands with it.
Section missingSection(BuildContext context, List<BaseItemDto> items) {
  final requests = SessionScope.of(context).requests;
  final row = itemSection(
    context,
    id: 'missing',
    title: t('not_in_library'),
    items: items,
    caption: (item) => captionOutside(requests, item),
  );
  return Section(
    id: row.id,
    height: row.height,
    builder: (node, {required isAutofocused}) =>
        Observe(requests.revision, builder: (_, _) => row.builder(node, isAutofocused: isAutofocused)),
  );
}
