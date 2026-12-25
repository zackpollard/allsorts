import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/artwork_image.dart';
import '../../components/button_row.dart';
import '../../components/channel_logo.dart';
import '../../components/edges.dart';
import '../../components/hand_button.dart';
import '../../components/item_card.dart';
import '../../components/pressable.dart';
import '../../components/room.dart';
import '../../components/room_text.dart';
import '../../components/spoken_heading.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../player/hand_buttons.dart';
import 'control_timeline.dart';
import 'hand_pad.dart';
import 'remote_clock.dart';
import 'volume_line.dart';

/// Another device under a thumb, as a remote is: what it has on, the buttons for that, its arrows, and at the foot the way
/// to go on here. Whatever the device cannot do is left out, and what it plays has the room then. Where there is little, the
/// arrows give way, then the words below signs, and then the line for the loudness, so that all of it is in sight. Only the
/// largest texts make the page scroll.
class HandRemote extends StatelessWidget {
  const HandRemote({
    super.key,
    required this.remote,
    required this.item,
    required this.news,
    required this.onName,
    required this.onSubtitles,
    required this.onAudio,
    required this.tiles,
    required this.ways,
    required this.timelineNode,
    required this.tilesNode,
    required this.waysNode,
  });

  static const _widest = 480.0;

  /// Between two halves, and what five buttons need in one of them.
  static const _middle = 32.0;
  static const _usualHalf = 4 * fingerRoom + HandTransport.height;

  /// With less, the half with the arrows gives way to the one with the buttons, down to what the tiles in it need.
  static const _leastMiddle = 16.0;
  static const _leastButtons = 264.0;
  static const _leastPad = 234.0;

  /// With less, the halves have to share out what is in them more closely, and then everything in them has to be small.
  static const _shortHalf = 300.0;
  static const _closeHalf = 268.0;

  /// With so much height nothing has to be close together, and with so little everything.
  static const _airy = 700.0;
  static const _dense = 520.0;

  static const _lineHeight = 48.0;
  static const _picture = Size(128, 72);
  static const _smallPicture = Size(106, 60);

  /// What a picture has to have before it is worth a line of its own.
  static const _leastPicture = 150.0;
  static const _belowPicture = 14.0;
  static const _ratio = 16 / 9;

  static const _tileHeight = 64.0;
  static const _wayHeight = 54.0;

  final RemotePlayer remote;

  /// What it has on, with all that is known about it. Null while there is nothing.
  final BaseItemDto? item;

  /// What is to be said about the device itself, which comes before when a film ends. Null for most of them.
  final String? news;

  /// Leads to the other devices.
  final VoidCallback onName;

  /// Null while there is nothing to choose.
  final VoidCallback? onSubtitles;
  final VoidCallback? onAudio;
  final List<RowAction> tiles;

  /// To go on here, or to leave the device.
  final List<RowAction> ways;
  final FocusNode timelineNode;
  final FocusNode tilesNode;
  final FocusNode waysNode;

  bool get _hasPad => HandPad.isFor(remote);

  bool get _hasVolume => item != null && remote.can(GeneralCommandType.setVolume);

  bool get _hasLine => item != null && remote.duration > Duration.zero;

  @override
  Widget build(BuildContext context) {
    final room = Room.of(context);
    final edges = WithinEdges.of(context);
    final head = room.hasColumn ? 0.0 : Room.lineTop + Sizes.corner;
    // With the way back beside the page, that is what these sides begin after.
    final usual = Room.sidesOf(context);
    final hasHalves = _divide(MediaQuery.sizeOf(context).width - usual.horizontal) != null;
    final sides = room.isLow && !hasHalves ? Room.sidesOf(context, inset: room.margin) : usual;
    return Stack(
      children: [
        Positioned.fill(
          top: edges.top + head,
          bottom: edges.bottom,
          left: sides.left,
          right: sides.right,
          child: LayoutBuilder(
            builder: (context, space) => switch (_divide(space.maxWidth)) {
              final halves? when _hasPad && (room.isLow || room.isWide) => _buildHalves(context, space, halves),
              final halves? when !_hasPad && room.isLow && item != null => _buildBeside(context, space, halves),
              _ => _buildUpright(context, space),
            },
          ),
        ),
        Positioned(
          top:
              edges.top +
              switch (room) {
                Room(isAmple: true) => (Sizes.topBar - Sizes.corner) / 2,
                Room(hasColumn: true) => 4,
                _ => Room.lineTop,
              },
          left: sides.left + (room.hasColumn ? 0 : fingerRoom),
          right: sides.right + fingerRoom,
          height: Sizes.corner,
          child: Center(child: _buildName()),
        ),
      ],
    );
  }

  Widget _buildName() => Semantics(
    button: true,
    child: Pressable(
      onPress: onName,
      child: SizedBox(
        height: Sizes.corner,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 9,
          children: [
            const Icon(AppIcons.cast, size: 20, color: Palette.accent),
            Flexible(
              child: SpokenHeading(
                child: Text(remote.name, style: TextStyles.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// How wide two halves are, and what is between them. Null where there is no room for two.
  static ({double buttons, double middle, double pad})? _divide(double width) {
    final half = min((width - _middle) / 2, _widest);
    if (half >= _usualHalf) {
      return (buttons: half, middle: _middle, pad: half);
    }

    final buttons = max(_leastButtons, (width - _leastMiddle) / 2);
    final pad = width - _leastMiddle - buttons;
    return pad < _leastPad ? null : (buttons: buttons, middle: _leastMiddle, pad: pad);
  }

  Widget _buildUpright(BuildContext context, BoxConstraints space) {
    final growth = RoomText.growthOf(context);
    final air = ((space.maxHeight - _dense) / (_airy - _dense)).clamp(0.0, 1.0);
    double gap(double least, double most) => least + (most - least) * air;
    final gaps = (above: gap(0, 14), line: gap(0, 10), pad: gap(5, 16), tiles: gap(7, 14), foot: gap(7, 16));
    double leftWith({required bool hasWords, required bool hasVolume}) =>
        space.maxHeight -
        (gaps.above + _wordsHeight(gap(0, 1), growth)) -
        _controlsHeight -
        (hasVolume ? _lineHeight : 0) -
        (tiles.isEmpty ? 0 : gaps.tiles + (hasWords ? _tileHeight : _lineHeight)) -
        (_hasLine ? gaps.line : 0) -
        gaps.foot * 2 -
        _wayHeight * growth -
        (_hasPad ? gaps.pad : 0);
    final least = _hasPad ? HandPad.least : 0;
    final hasWords = !RoomText.isLarge(context) && leftWith(hasWords: true, hasVolume: _hasVolume) >= least;
    final isLoudOnPad = _hasPad && _hasVolume && leftWith(hasWords: hasWords, hasVolume: true) < least;
    final hasVolume = _hasVolume && !isLoudOnPad;
    final left = leftWith(hasWords: hasWords, hasVolume: hasVolume);
    final pad = _hasPad ? left.clamp(HandPad.least, HandPad.most) : 0.0;
    final width = min(space.maxWidth, _widest);
    // What the arrows do not take is for the picture.
    final large = item == null || left - pad < _leastPicture
        ? 0.0
        : min(left - pad, width / (item!.isHeard ? 1 : _ratio) + _belowPicture);
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: gaps.above),
        if (large > 0) ...[
          SizedBox(
            height: large,
            child: Align(alignment: Alignment.topCenter, child: _buildLargePicture(Size(width, large - _belowPicture))),
          ),
        ],
        _buildWords(context, picture: large > 0 ? null : Size.lerp(_smallPicture, _picture, air)),
        ..._buildControls(gaps.line, hasVolume: hasVolume),
        if (_hasPad) ...[SizedBox(height: gaps.pad), HandPad(remote: remote, height: pad, hasVolume: isLoudOnPad)],
        if (tiles.isNotEmpty) ...[SizedBox(height: gaps.tiles), _buildTiles(hasWords: hasWords)],
        SizedBox(height: gaps.foot),
        _buildWays(),
        SizedBox(height: gaps.foot),
      ],
    );
    return _Scrolling(
      height: space.maxHeight,
      child: Center(
        child: SizedBox(width: width, child: column),
      ),
    );
  }

  Widget _buildHalves(
    BuildContext context,
    BoxConstraints space,
    ({double buttons, double middle, double pad}) halves,
  ) {
    final name = Room.of(context).hasColumn ? Sizes.corner + 4.0 : 0.0;
    final isClose = space.maxHeight - name - 12 < _closeHalf;
    final gaps = isClose ? (tiles: 8.0, ways: 6.0, foot: 6.0) : (tiles: 12.0, ways: 10.0, foot: 12.0);
    final height = space.maxHeight - name - gaps.foot;
    final isShort = height < _shortHalf;
    final hasWords = !isShort && !RoomText.isLarge(context);
    final large = item == null ? 0.0 : height - _controlsHeight - (_hasVolume ? _lineHeight : 0) - _wayHeight - 140;
    final picture = min(large, halves.buttons / _ratio);
    final hasVolumeAbovePad = _hasVolume && isShort && !isClose;
    final below =
        (tiles.isEmpty ? 0.0 : gaps.tiles + (hasWords ? _tileHeight : _lineHeight)) +
        (hasVolumeAbovePad ? _lineHeight : 0);
    return _Scrolling(
      height: space.maxHeight,
      child: Padding(
        padding: EdgeInsets.only(top: name, bottom: gaps.foot),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: halves.middle,
          children: [
            SizedBox(
              width: halves.buttons,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (picture >= _leastPicture) ...[
                    SizedBox(
                      height: picture,
                      child: Center(child: _buildLargePicture(Size(halves.buttons, picture))),
                    ),
                    const SizedBox(height: 14),
                  ],
                  _buildWords(context, picture: picture >= _leastPicture ? null : _smallPicture),
                  ..._buildControls(2, hasVolume: _hasVolume && !isShort, isClose: isClose),
                  SizedBox(height: gaps.ways),
                  _buildWays(),
                ],
              ),
            ),
            SizedBox(
              width: halves.pad,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasVolumeAbovePad) _buildVolume(),
                  HandPad(
                    remote: remote,
                    height: (height - below).clamp(HandPad.least, HandPad.most),
                    hasVolume: isClose && _hasVolume,
                  ),
                  if (tiles.isNotEmpty) ...[SizedBox(height: gaps.tiles), _buildTiles(hasWords: hasWords)],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// For a device without arrows: what it has on, and everything for that beside it.
  Widget _buildBeside(
    BuildContext context,
    BoxConstraints space,
    ({double buttons, double middle, double pad}) halves,
  ) {
    const foot = 6.0;
    final growth = RoomText.growthOf(context);
    final name = Room.of(context).hasColumn ? Sizes.corner + 4.0 : 0.0;
    final height = space.maxHeight - name - foot;
    final least = _controlsHeight + (_hasVolume ? _lineHeight : 0) + _wayHeight * growth;
    // With no room for a line of their own, the tiles are signs beside the way back to this device.
    final hasTiles = tiles.isNotEmpty && height - least >= _lineHeight;
    final left = height - least - (hasTiles ? _lineHeight : 0);
    final hasWords = left >= _tileHeight - _lineHeight && !RoomText.isLarge(context);
    final gap = ((left - (hasWords ? _tileHeight - _lineHeight : 0)) / 2).clamp(2.0, 12.0);
    final picture = min(height - _belowPicture - _wordsHeight(0, growth), halves.pad / (item!.isHeard ? 1 : _ratio));
    return _Scrolling(
      height: space.maxHeight,
      child: Padding(
        padding: EdgeInsets.only(top: name, bottom: foot),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: halves.middle,
          children: [
            SizedBox(
              width: halves.pad,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: _belowPicture,
                children: [_buildLargePicture(Size(halves.pad, picture)), _buildWords(context)],
              ),
            ),
            SizedBox(
              width: halves.buttons,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ..._buildControls(0, hasVolume: _hasVolume),
                  if (hasTiles) ...[SizedBox(height: gap), _buildTiles(hasWords: hasWords)],
                  SizedBox(height: gap),
                  _buildWays(beside: hasTiles ? const [] : tiles),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _wordsHeight(double air, double growth) =>
      max((_smallPicture.height + (_picture.height - _smallPicture.height) * air), 58 * growth);

  /// Without the line for the loudness.
  double get _controlsHeight => (item == null ? 0 : HandTransport.height) + (_hasLine ? _lineHeight : 0);

  Widget _buildLargePicture(Size room) {
    final item = this.item!;
    final ratio = item.isHeard ? 1.0 : _ratio;
    final width = min(room.width, room.height * ratio);
    return _buildPicture(item, Size(width, width / ratio));
  }

  Widget _buildPicture(BaseItemDto item, Size size) => remote.isChannel
      ? ChannelLogo(logo: item.poster, name: item.name ?? '', size: size)
      : ClipRRect(
          borderRadius: BorderRadius.circular(Sizes.radius),
          child: SizedBox.fromSize(
            size: size,
            child: ArtworkImage(
              artwork: item.isHeard ? item.poster : item.wide ?? item.poster,
              width: size.width,
              icon: item.isHeard ? AppIcons.music : AppIcons.movie,
            ),
          ),
        );

  /// On a channel, the programme is what matters.
  Widget _buildWords(BuildContext context, {Size? picture}) {
    final item = this.item;
    if (item == null) {
      return SizedBox(
        height: _smallPicture.height,
        child: Center(
          child: Text(
            news ?? t('device_idle'),
            style: TextStyles.body.copyWith(color: Palette.textMuted),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final programme = remote.isChannel ? item.currentProgram : null;
    final (:title, :detail) = captionAnywhere(item);
    final isLarge = RoomText.isLarge(context);
    return Row(
      spacing: 16,
      children: [
        if (picture != null && !isLarge) _buildPicture(item, item.isHeard ? Size.square(picture.height) : picture),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              SpokenHeading(
                child: Text(
                  programme?.name ?? title,
                  style: TextStyles.heading.copyWith(fontSize: 22),
                  maxLines: detail == null || isLarge ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              RemoteClock(
                remote: remote,
                builder: (context) => Text(
                  news ?? [programme == null ? detail : title, _describeEnd(context)].nonNulls.join('  ·  '),
                  style: TextStyles.small,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String? _describeEnd(BuildContext context) {
    final left = remote.duration - remote.position;
    return !remote.isPlaying || left <= Duration.zero || item!.isHeard
        ? null
        : t('ends_at', {'time': formatTime(ServicesScope.of(context).now().toLocal().add(left))});
  }

  List<Widget> _buildControls(double gap, {required bool hasVolume, bool isClose = false}) => [
    if (_hasLine) ...[
      SizedBox(height: gap),
      SizedBox(
        height: _lineHeight,
        child: ControlTimeline(remote: remote, focusNode: timelineNode),
      ),
    ],
    if (item != null) ...[
      SizedBox(height: _hasLine ? 0 : gap),
      HandTransport(
        remote: remote,
        onSubtitles: onSubtitles,
        onAudio: onAudio,
        most: isClose ? fingerRoom : HandTransport.height,
      ),
    ],
    if (hasVolume) _buildVolume(),
  ];

  Widget _buildVolume() => SizedBox(
    height: _lineHeight,
    child: VolumeLine(remote: remote),
  );

  Widget _buildTiles({required bool hasWords}) =>
      ButtonRow(kind: hasWords ? RowKind.tiles : RowKind.tools, focusNode: tilesNode, actions: tiles);

  Widget _buildWays({List<RowAction> beside = const []}) => ButtonRow(
    kind: RowKind.start,
    focusNode: waysNode,
    isAutofocused: true,
    actions: [
      ...ways,
      for (final RowAction(:label, :icon, :onSelect) in beside)
        RowAction(label: label, icon: icon, isIconOnly: true, onSelect: onSelect),
    ],
  );
}

/// As high as the page, or higher and then it scrolls.
class _Scrolling extends StatelessWidget {
  const _Scrolling({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: child,
    ),
  );
}

/// The buttons for what a device plays, with pause in the middle: seconds back and on, or the songs and channels before and
/// after it.
class HandTransport extends StatelessWidget {
  const HandTransport({super.key, required this.remote, this.onSubtitles, this.onAudio, this.most = height});

  /// Of the button for pause, which gives way first where there is little room.
  static const height = 68.0;
  static const _most = 56.0;
  static const _signShare = 36 / height;

  final RemotePlayer remote;
  final VoidCallback? onSubtitles;
  final VoidCallback? onAudio;

  /// How high it may be.
  final double most;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: most,
    child: LayoutBuilder(
      builder: (context, space) {
        final pause = min(most, space.maxWidth - 4 * fingerRoom);
        return _build(context, size: min(_most, (space.maxWidth - pause) / 4), pause: pause);
      },
    ),
  );

  Widget _build(BuildContext context, {required double size, required double pause}) {
    final profile = SessionScope.of(context).profile;
    final canSeek = remote.playState.canSeek ?? false;
    final isSong = remote.item?.isSong ?? false;
    final previous = _tool(AppIcons.previous, t('previous'), remote.previous, size: size);
    final next = _tool(AppIcons.next, t('next'), remote.next, size: size);
    final back = _skip(profile.skipBackLength, isForward: false, canSeek: canSeek, size: size);
    final forward = _skip(profile.skipForwardLength, isForward: true, canSeek: canSeek, size: size);
    final subtitles = _tool(AppIcons.subtitles, t('subtitles'), onSubtitles, size: size);
    final audio = _tool(AppIcons.audio, t('audio'), onAudio, size: size);
    final (left, right) = switch (null) {
      _ when remote.isChannel => ([subtitles, previous], [next, audio]),
      _ when isSong => ([_buildShuffle(size), previous], [next, _buildRepeat(size)]),
      _ when remote.item?.isHeard ?? false => ([previous, back], [forward, next]),
      _ => ([subtitles, back], [forward, audio]),
    };
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          ...left,
          HandButton(
            label: t(remote.isPlaying ? 'pause' : 'play'),
            size: pause,
            ground: Palette.surfaceRaised,
            onPress: () => unawaited(remote.togglePause()),
            child: Icon(
              remote.isPlaying ? AppIcons.pause : AppIcons.play,
              size: pause * _signShare,
              color: Palette.text,
            ),
          ),
          ...right,
        ],
      ),
    );
  }

  Widget _tool(IconData icon, String label, FutureOr<void> Function()? onPress, {required double size}) =>
      HandButton.tool(
        HandTool(icon: icon, label: label, onPress: onPress),
        size: size,
        iconSize: 28,
      );

  Widget _skip(Duration length, {required bool isForward, required bool canSeek, required double size}) => HandButton(
    label: t(isForward ? 'skip_forward' : 'skip_back'),
    size: size,
    onPress: canSeek ? () => unawaited(remote.seekBy(isForward ? length : -length)) : null,
    child: SkipSign(length: length, isForward: isForward),
  );

  Widget _buildShuffle(double size) {
    final isOn = remote.playState.playbackOrder == PlaybackOrder.shuffle;
    return _choice(
      AppIcons.shuffle,
      t('shuffle'),
      isOn: isOn,
      size: size,
      onPress: remote.can(GeneralCommandType.setShuffleQueue)
          ? () => unawaited(remote.setOrder(isOn ? PlaybackOrder.defaultValue : PlaybackOrder.shuffle))
          : null,
    );
  }

  Widget _buildRepeat(double size) {
    final repeat = remote.playState.repeatMode ?? RepeatMode.repeatNone;
    return _choice(
      repeat == RepeatMode.repeatOne ? AppIcons.repeatOne : AppIcons.repeat,
      t('repeat'),
      isOn: repeat != RepeatMode.repeatNone,
      size: size,
      onPress: remote.can(GeneralCommandType.setRepeatMode) ? () => unawaited(remote.setRepeat(repeat.after)) : null,
    );
  }

  Widget _choice(
    IconData icon,
    String label, {
    required bool isOn,
    required double size,
    required VoidCallback? onPress,
  }) => HandButton(
    label: '$label, ${t(isOn ? 'on' : 'off')}',
    size: size,
    onPress: onPress,
    child: Icon(icon, size: 26, color: isOn ? Palette.accent : Palette.text),
  );
}
