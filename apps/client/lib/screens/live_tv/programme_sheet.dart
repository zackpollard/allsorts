import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_tiles.dart';
import '../../components/channel_logo.dart';
import '../../components/clock.dart';
import '../../components/option_menu.dart';
import '../../components/panel.dart';
import '../../components/pressable.dart';
import '../../components/question.dart';
import '../../components/room.dart';
import '../../components/server_picture.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../item_menu.dart';
import 'live_tv_actions.dart';
import 'live_tv_texts.dart';

/// What a programme is about, and what to do about it, for a finger. A box in the guide is small under one, and to watch
/// the wrong one costs a tuner.
Future<void> showProgrammeSheet(BuildContext context, Programme programme) async {
  final chosen = await showOver<ItemAction>(context, (_) => ProgrammeSheet(programme: programme, page: context));
  if (chosen != null && context.mounted) {
    await chosen.onSelect();
  }
}

class ProgrammeSheet extends StatefulWidget {
  const ProgrammeSheet({super.key, required this.programme, required this.page});

  final Programme programme;

  /// Where what is chosen here happens, once the sheet is gone.
  final BuildContext page;

  @override
  State<ProgrammeSheet> createState() => _ProgrammeSheetState();
}

class _ProgrammeSheetState extends State<ProgrammeSheet> {
  late final LiveTv _liveTv = SessionScope.of(context).liveTv;
  late final void Function() _stop;
  late Programme _programme = widget.programme;

  /// All that is known. The guide itself comes with little of it.
  BaseItemDto? _item;

  /// Since when there is a recording to watch.
  DateTime? _recordedSince;

  /// The one thing to do about it now, if there is one.
  ItemAction? _main;
  final _list = FocusNode();
  final _foot = FocusNode();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _stop = _liveTv.revision.listen((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _stop();
    _list.dispose();
    _foot.dispose();
    super.dispose();
  }

  /// What the guide knows is enough for most of it.
  Future<void> _load() async {
    final logger = ServicesScope.of(context).logger;
    try {
      final item = await _liveTv.getProgramme(widget.programme.id);
      if (!mounted) {
        return;
      }

      setState(() {
        _item = item;
        _programme = Programme.of(item) ?? _programme;
      });
      if (_programme.isRecordingAt(_liveTv.now())) {
        final recording = await _liveTv.findRunningRecording(_programme);
        if (mounted) {
          setState(() => _recordedSince = recording?.dateCreated);
        }
      }
    } on Exception catch (error) {
      logger.debug('No more about the programme: $error');
    }
  }

  /// The button at the foot comes after the list, for whoever goes on with a keyboard.
  bool _onPress(RemotePress press) {
    switch (press.key) {
      case RemoteKey.down when _list.hasFocus:
        _foot.requestFocus();
      case RemoteKey.up when _foot.hasFocus:
        _list.requestFocus();
      case RemoteKey.select when _foot.hasFocus && !press.isRepeat:
        Navigator.of(context).pop(_main);
      case _:
        return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => EveryMinute(
    builder: (context, _) {
      final now = _liveTv.now();
      final actions = programmeActions(widget.page, _programme, recordedSince: _recordedSince);
      final main = _main = hasMainAction(widget.page, _programme) ? actions.first : null;
      return RemoteArea(
        canFocus: false,
        onPress: _onPress,
        child: Panel(
          title: null,
          foot: main == null
              ? null
              : Focus(
                  focusNode: _foot,
                  child: Pressable(
                    onPress: () => Navigator.of(context).pop(main),
                    child: BroadButton(
                      icon: Icon(main.icon),
                      label: _programme.isOnAt(now) ? t('watch_it_live') : main.label,
                      isFocused: true,
                    ),
                  ),
                ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Heading(programme: _programme, item: _item, now: now),
              Flexible(
                child: OptionList(
                  focusNode: _list,
                  isAutofocused: true,
                  options: [
                    for (final action in actions)
                      if (action != main)
                        Option(value: action, label: action.label, detail: action.detail, icon: action.icon),
                  ],
                  onSelect: (option) => Navigator.of(context).pop(option.value),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// What it is, on which channel and when.
class _Heading extends StatelessWidget {
  const _Heading({required this.programme, required this.item, required this.now});

  static const _picture = Size(128, 72);
  static const _logo = Size(32, 20);
  static const _lines = 3;

  final Programme programme;

  /// Null until more is known.
  final BaseItemDto? item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final Session(:guide, :liveTv) = SessionScope.of(context);
    final channel = guide.channelOf(programme);
    final logo = channel.channelLogo ?? programme.channelLogo ?? item?.channelLogo;
    // The rows below matter more where there is little from top to bottom. Details has it all.
    final hasRoom = !Room.of(context).isLow;
    final hasPicture = hasRoom && (logo != null || item?.wide != null);
    final overview = item?.overview ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            spacing: 14,
            children: [
              if (hasPicture) _buildPicture(context, channelLogo: logo),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(programme.name, style: TextStyles.heading, maxLines: _lines, overflow: TextOverflow.ellipsis),
                    Row(
                      spacing: 8,
                      children: [
                        if (logo != null) ChannelLogo(logo: logo, name: '', size: _logo),
                        Flexible(
                          child: Text(
                            [?(channel.channelNumber ?? item?.channelNumber), ?channel.name].join('  '),
                            style: TextStyles.small,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(children: _facts(liveTv.settings)),
            style: TextStyles.small.copyWith(color: Palette.text),
          ),
          if (hasRoom)
            // What is below stays where a finger may already be.
            AnimatedSize(
              duration: routeDuration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: overview.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(overview, style: TextStyles.body, maxLines: _lines, overflow: TextOverflow.ellipsis),
                    ),
            ),
        ],
      ),
    );
  }

  /// The logo of the channel stands in for it, also until it is there.
  Widget _buildPicture(BuildContext context, {required Artwork? channelLogo}) {
    final ground = Container(
      color: Palette.surfaceRaised,
      alignment: Alignment.center,
      child: ChannelLogo(logo: channelLogo, name: '', size: _picture / 2),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(Sizes.radius),
      child: SizedBox.fromSize(
        size: _picture,
        child: switch (item?.wide) {
          null => ground,
          final Artwork picture => ServerPicture(
            image: artworkProvider(context, picture, _picture.width),
            fit: BoxFit.cover,
            label: '',
            fallback: ground,
          ),
        },
      ),
    );
  }

  List<InlineSpan> _facts(GuideSettings settings) {
    final isOn = programme.isOnAt(now);
    final (word, color) = switch (describePlan(programme, now: now)) {
      final String plan => (plan, programme.plan == RecordingPlan.skipped ? Palette.textMuted : Palette.recordingText),
      null => (badgeOf(programme, settings), Palette.accent),
    };
    return [
      TextSpan(
        text: [
          if (!isOn && dayOf(programme.start) != dayOf(now)) describeDay(programme.start.toLocal(), today: now),
          formatSpan(programme.start, programme.end),
          if (isOn)
            t('time_left', {'time': formatRuntime(programme.end.difference(now))})
          else if (programme.isOverAt(now))
            t('programme_ended')
          else
            formatRuntime(programme.end.difference(programme.start)),
          ?episodeOf(programme),
        ].join(' · '),
      ),
      if (word != null) ...[
        const TextSpan(text: ' · '),
        TextSpan(
          text: word,
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      ],
    ];
  }
}
