import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/observe.dart';
import '../../components/section_column.dart';
import '../../i18n.dart';
import '../../scope.dart';
import '../details/related_sections.dart';
import 'request_texts.dart';

/// Hands [builder] what is not in the library around [item]. Until that is known, and when it cannot be had, it is an
/// empty list.
class MissingAround extends StatefulWidget {
  const MissingAround({super.key, required this.item, required this.builder});

  final BaseItemDto item;
  final Widget Function(BuildContext context, List<BaseItemDto> missing) builder;

  @override
  State<MissingAround> createState() => _MissingAroundState();
}

class _MissingAroundState extends State<MissingAround> {
  List<BaseItemDto> _missing = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final requests = SessionScope.of(context).requests;
    final logger = ServicesScope.of(context).logger;
    try {
      final missing = await requests.getMissingAround(widget.item);
      if (mounted) {
        setState(() => _missing = missing);
      }
    } on Exception catch (error) {
      logger.debug('What is missing around it did not load: $error');
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _missing);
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
