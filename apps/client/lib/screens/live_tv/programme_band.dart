import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import '../../format.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_tv_texts.dart';

/// What the remote is on in the guide, in more words than fit in its box.
class ProgrammeBand extends StatefulWidget {
  const ProgrammeBand({super.key, required this.channel, required this.programme});

  static const height = 118.0;

  final BaseItemDto? channel;

  /// Null for a time without one, and for the channel itself.
  final Programme? programme;

  @override
  State<ProgrammeBand> createState() => _ProgrammeBandState();
}

class _ProgrammeBandState extends State<ProgrammeBand> {
  /// By programme, so that going back to one does not ask again.
  final _summaries = <String, String>{};
  Timer? _rest;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(ProgrammeBand old) {
    super.didUpdateWidget(old);
    if (old.programme?.id != widget.programme?.id) {
      _wait();
    }
  }

  @override
  void dispose() {
    _rest?.cancel();
    super.dispose();
  }

  /// The guide itself comes without descriptions, because they are most of what the server would send.
  void _wait() {
    _rest?.cancel();
    final id = widget.programme?.id;
    if (id != null && !_summaries.containsKey(id)) {
      _rest = Timer(backdropDelay, () => unawaited(_load(id)));
    }
  }

  Future<void> _load(String id) async {
    final logger = ServicesScope.of(context).logger;
    try {
      final item = await SessionScope.of(context).liveTv.getProgramme(id);
      _summaries[id] = item.overview ?? '';
      if (mounted) {
        setState(() {});
      }
    } on Exception catch (error) {
      logger.debug('No description: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final programme = widget.programme;
    final channel = widget.channel;
    if (programme == null) {
      return _texts(channel?.name ?? '', [?channel?.channelNumber]);
    }

    final liveTv = SessionScope.of(context).liveTv;
    return _texts(
      programme.name,
      [
        formatSpan(programme.start, programme.end),
        ?channel?.name,
        ?episodeOf(programme),
        formatRuntime(programme.end.difference(programme.start)),
      ],
      badge: badgeOf(programme, liveTv.settings),
      plan: describePlan(programme, now: liveTv.now()),
      summary: _summaries[programme.id],
    );
  }

  Widget _texts(String title, List<String> facts, {String? badge, String? plan, String? summary}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: TextStyles.heading.copyWith(fontSize: 25, height: 1.2),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: 3),
      Text.rich(
        TextSpan(
          children: [
            if (plan != null)
              TextSpan(
                text: '$plan   ',
                style: const TextStyle(color: Palette.recording, fontWeight: FontWeight.w700),
              ),
            if (badge != null)
              TextSpan(
                text: '$badge   ',
                style: const TextStyle(color: Palette.accent, fontWeight: FontWeight.w700),
              ),
            TextSpan(text: facts.where((fact) => fact.isNotEmpty).join('   ')),
          ],
        ),
        style: TextStyles.small.copyWith(color: Palette.text),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: 5),
      if (summary != null)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Sizes.widestText),
          child: Text(
            summary,
            style: TextStyles.small.copyWith(height: 1.35, fontWeight: FontWeight.w400),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
  );
}
