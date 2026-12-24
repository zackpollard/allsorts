import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/load_view.dart';
import '../../components/observe.dart';
import '../../components/pull_to_load.dart';
import '../../components/room.dart';
import '../../components/spinner.dart';
import '../../components/split_page.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import 'live_tv_actions.dart';
import 'programme_rows.dart';

/// One channel, and everything that is coming on it.
class ChannelScreen extends StatelessWidget {
  const ChannelScreen({super.key, required this.channelId});

  final String channelId;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return ColoredBox(
      color: Palette.background,
      child: LoadView(
        load: () => session.liveTv.getChannel(channelId),
        reloadOn: session.library.revision,
        builder: (context, channel) => _ChannelPage(channel: channel),
      ),
    );
  }
}

class _ChannelPage extends StatefulWidget {
  const _ChannelPage({required this.channel});

  final BaseItemDto channel;

  @override
  State<_ChannelPage> createState() => _ChannelPageState();
}

class _ChannelPageState extends State<_ChannelPage> {
  static const _picture = Size(190, 100);

  late final LiveTv _liveTv = SessionScope.of(context).liveTv;
  late final PagedList<BaseItemDto> _coming = _liveTv.listComing(widget.channel.id!);
  late final void Function() _stop;
  final _actions = FocusNode();
  final _rows = FocusNode();

  @override
  void initState() {
    super.initState();
    _stop = _liveTv.revision.listen((_) => _coming.refresh());
    unawaited(_coming.ensure(0));
  }

  @override
  void dispose() {
    _stop();
    _actions.dispose();
    _rows.dispose();
    super.dispose();
  }

  Programme? _at(int index) {
    unawaited(_coming.ensure(index));
    final item = _coming[index];
    return item == null ? null : Programme.of(item);
  }

  @override
  Widget build(BuildContext context) => PullToLoad(
    onLoad: _coming.renew,
    child: Observe(_coming.revision, builder: (context, _) => _buildPage(context)),
  );

  Widget _buildPage(BuildContext context) {
    final channel = widget.channel;
    return SplitPage(
      picture: ChannelLogo(
        logo: channel.channelLogo,
        name: channel.name ?? '',
        size: _picture,
        alignment: AlignmentDirectional.centerStart,
      ),
      pictureSize: _picture,
      kicker: channel.channelNumber,
      title: channel.name ?? '',
      facts: '',
      isAutofocused: true,
      actionsNode: _actions,
      actions: [
        for (final action in channelActions(context, channel, isOwnPage: true))
          RowAction(
            label: action.label,
            icon: action.icon,
            // Whoever may not watch has none.
            isMain: action.icon == AppIcons.play,
            onSelect: () => unawaited(Future.sync(action.onSelect)),
          ),
      ],
      rowsNode: _rows,
      instead: switch (_coming.total) {
        null when _coming.failure == null => const Center(child: Spinner()),
        null => ErrorPanel.of(_coming.failure!, focusNode: _rows, onRetry: () => unawaited(_coming.retry(0))),
        0 => Center(
          child: Text(t('channel_no_guide'), style: TextStyles.heading, textAlign: TextAlign.center),
        ),
        _ => null,
      },
      rows: (context) => ProgrammeRows(
        count: _coming.total!,
        at: _at,
        hasChannel: false,
        top: Room.of(context).titleTop,
        focusNode: _rows,
        onSelect: (programme) => selectProgramme(context, programme),
        onHold: (programme) => unawaited(showProgrammeMenu(context, programme)),
      ),
    );
  }
}
