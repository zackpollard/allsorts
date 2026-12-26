import 'dart:async';
import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/edges.dart';
import '../../components/room.dart';
import '../../components/tv_canvas.dart';
import '../../components/way_back.dart';
import '../../constants.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../quality_words.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../live_tv/live_controls.dart';
import 'live_graphs.dart';

/// What is played and what the server does to it, for people who want to know why.
class PlaybackInfo extends StatefulWidget {
  const PlaybackInfo({super.key, required this.playback, required this.hasControls, this.head = 0}) : _isWithin = false;

  /// As wide as what it stands in, among the controls instead of over the picture.
  const PlaybackInfo.within({super.key, required this.playback}) : hasControls = true, head = 0, _isWithin = true;

  final Playback playback;

  /// Whether the controls are in sight.
  final bool hasControls;

  /// What the controls at the head of the picture take. It stays below that, so that it does not jump when they come.
  final double head;
  final bool _isWithin;

  @override
  State<PlaybackInfo> createState() => _PlaybackInfoState();
}

class _PlaybackInfoState extends State<PlaybackInfo> {
  static const _labelWidth = 130.0;
  static const _width = 560.0;
  static const _gap = 5.0;

  /// The graphs beside the facts, where both below each other would reach down to the controls.
  static const _graphsWidth = 344.0;
  static const _graphLabelWidth = 84.0;

  /// Above the controls of a low window it is drawn smaller, down to this. Where not even that much is free, it takes the
  /// whole height once the controls are gone, because nobody could read it otherwise.
  static const _leastHeight = 160.0;

  /// With the graphs beside them the facts need this much, and are drawn smaller where there is less.
  static const _leastWidth = 800.0;
  static const _space = 8.0;

  late final VideoExtras _extras = VideoExtras(
    client: SessionScope.of(context).client,
    logger: ServicesScope.of(context).logger,
  );
  late final Timer _refresh;
  late final Timer _looks;
  TranscodingInfo? _conversion;
  ShownRange? _shown;
  PictureWork? _work;
  int? _measuredBitrate;
  bool _isAsking = false;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(infoRefresh, (_) => unawaited(_ask()));
    unawaited(_ask());
    _looks = Timer.periodic(liveStatsRefresh, (_) => unawaited(_look()));
    unawaited(_look());
  }

  @override
  void dispose() {
    _refresh.cancel();
    _looks.cancel();
    super.dispose();
  }

  Future<void> _ask() async {
    if (_isAsking) {
      return;
    }

    _isAsking = true;
    final stats = widget.playback.liveStats;
    final asked = stats.view;
    final isAsMade = widget.playback.state.value.method == PlayMethod.directPlay;
    final (conversion, shown, work) = await (
      isAsMade ? Future<TranscodingInfo?>.value() : _extras.getConversion(),
      widget.playback.getShownRange(),
      widget.playback.getPictureWork(),
    ).wait;
    _isAsking = false;
    if (mounted) {
      stats.hear(conversion, asked: asked);
      setState(() {
        _conversion = conversion;
        _shown = shown;
        _work = work;
      });
    }
  }

  /// The graphs follow by themselves. What the video really needs also stands in one of the rows above them.
  Future<void> _look() async {
    final stats = widget.playback.liveStats;
    await stats.measure(made: stats.conversion.made);
    final bitrate = stats.samples.value.lastOrNull?.bitrate;
    if (mounted && bitrate != _measuredBitrate) {
      setState(() => _measuredBitrate = bitrate);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.playback.state.value;
    final conversion = state.method == PlayMethod.directPlay ? null : _conversion;
    final platform = ServicesScope.of(context).platform;
    final facts = _buildFacts(
      describePlayback(
        state,
        conversion,
        _shown,
        hasSoundOutput: platform.hasSoundOutput?.value ?? true,
        work: _work,
        measuredBitrate: _measuredBitrate,
        percentConverted: widget.playback.liveStats.conversion.percent,
        isFromHere: widget.playback.isFromHere,
        isCodecSkipped: widget.playback.isCodecSkipped,
      ),
    );
    LiveGraphs graphs(double labelWidth) => LiveGraphs(stats: widget.playback.liveStats, labelWidth: labelWidth);
    if (widget._isWithin) {
      return Column(mainAxisSize: MainAxisSize.min, spacing: _gap, children: [facts, graphs(_labelWidth)]);
    }

    // A window can be lower than a TV, and has the way back in this corner.
    final isLow = platform.isNear && TvCanvas.missingHeight(context) > 0;
    final screen = MediaQuery.sizeOf(context);
    final edges = WithinEdges.of(context);
    final arrow = BackArrow.placeIn(context);
    final (left, top) = (
      edges.start + arrow.start + BackArrow.sizeIn(context) + _space,
      edges.top + (isLow ? arrow.top : max(arrow.top, widget.head)),
    );
    final available = screen.width - left - Room.marginsOf(context).end;
    final height = screen.height - top - max(_space, edges.bottom);
    final aboveControls = screen.height - top - _space - LiveControls.height;
    if (isLow && widget.hasControls && aboveControls < _leastHeight) {
      return const SizedBox.shrink();
    }

    final panel = Container(
      width: isLow ? max(_leastWidth, min(_width + _graphsWidth, available)) : min(_width, available),
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
      decoration: BoxDecoration(color: Palette.scrim, borderRadius: BorderRadius.circular(Sizes.radius)),
      child: isLow
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 24,
              children: [
                Expanded(child: facts),
                SizedBox(width: _graphsWidth, child: graphs(_graphLabelWidth)),
              ],
            )
          : Column(mainAxisSize: MainAxisSize.min, spacing: _gap, children: [facts, graphs(_labelWidth)]),
    );
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: platform.isNear ? EdgeInsets.only(left: left, top: top) : const EdgeInsets.all(40),
        child: isLow
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: available,
                  maxHeight: aboveControls < _leastHeight ? height : aboveControls,
                ),
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.topLeft, child: panel),
              )
            : panel,
      ),
    );
  }

  Widget _buildFacts(List<(String label, String value)> facts) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: _gap,
    children: [
      for (final (label, value) in facts)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _labelWidth,
              child: Text(label, style: TextStyles.small),
            ),
            Expanded(
              child: Text(value, style: TextStyles.small.copyWith(color: Palette.text)),
            ),
          ],
        ),
    ],
  );
}

/// Leaves out whatever is unknown. Of a channel the server only guesses the bitrates. Once [measuredBitrate] is known,
/// it takes their place wherever it is about the same thing.
List<(String label, String value)> describePlayback(
  PlaybackState state,
  TranscodingInfo? conversion,
  ShownRange? shown, {
  bool hasSoundOutput = true,
  PictureWork? work,
  int? measuredBitrate,
  double? percentConverted,
  bool isFromHere = false,
  bool isCodecSkipped = false,
}) {
  final source = state.source;
  final video = source?.videoStream;
  final isPictureKept = conversion?.isVideoDirect ?? true;
  final audio = state.audioStreams.where((stream) => stream.index == state.audioIndex).firstOrNull;
  final quality = isFromHere ? state.copy?.quality : state.quality;
  final copied = state.copy?.made ?? state.copy?.promised;
  final rows = [
    (t('info_delivery'), [_describeDelivery(state, conversion)]),
    // The other ones say it all by what comes.
    (t('quality'), [if (quality != null && quality.custom != null) describeQuality(quality)]),
    if (copied != null)
      (
        t('on_this_device'),
        [
          if (copied.codec case final String codec) formatCodec(codec),
          _describeSize(copied.width, copied.height),
          if (copied.bitrate case final int bitrate) formatBitrate(bitrate),
        ],
      ),
    (
      t('info_file'),
      [
        source?.container?.toUpperCase(),
        if (source?.size case final int size) formatSize(size),
        if (source?.bitrate case final int bitrate when measuredBitrate == null) formatBitrate(bitrate),
      ],
    ),
    (
      t('info_picture'),
      [
        if (video?.codec case final String codec) formatCodec(codec),
        _describeSize(video?.width, video?.height),
        formatRange(video?.videoRangeType) ?? video?.videoRange?.value,
        if (video?.realFrameRate ?? video?.averageFrameRate case final double rate) _describeRate(rate),
        if ((isPictureKept ? measuredBitrate : null) ?? video?.bitRate case final int bitrate) formatBitrate(bitrate),
      ],
    ),
    (
      t('info_shown'),
      [
        formatRange(shown?.range),
        if (shown?.isConverted ?? false) t('no_hdr'),
        if (work?.screenRate case final double rate) '${formatShort(rate, decimals: 3)} Hz',
      ],
    ),
    (
      t('info_decoder'),
      [
        switch (work?.decoder) {
          PictureDecoder.graphicsChip => t('info_graphics_chip'),
          PictureDecoder.processor => t('info_processor'),
          null => null,
        },
        if (work?.dropped case final int count) t('info_dropped', {'count': count}),
        work?.name,
        if (work?.tries case final int count when count > 1) t('info_tries', {'count': count}),
      ],
    ),
    (
      t('audio'),
      [
        if (audio?.codec case final String codec) formatCodec(codec),
        audio?.channelLayout,
        if (audio?.sampleRate case final int rate) '${formatShort(rate / 1000)} kHz',
        if (audio?.bitRate case final int bitrate) formatBitrate(bitrate),
        if (!hasSoundOutput) t('no_sound_output'),
      ],
    ),
    (t('subtitles'), [state.subtitleStream?.displayTitle]),
    if (conversion != null) ...[
      (
        t('info_sent_as'),
        [
          if (conversion.videoCodec case final String codec) formatCodec(codec),
          _describeSize(conversion.width, conversion.height),
          if (conversion.audioCodec case final String codec) formatCodec(codec),
          if (measuredBitrate ?? conversion.bitrate case final int bitrate) formatBitrate(bitrate),
        ],
      ),
      (
        t('info_reason'),
        [
          if (isCodecSkipped) t('info_codec_slow', {'codec': formatCodec(state.custom!.codec!)}),
          ...conversion.transcodeReasons.map(_describeReason),
        ],
      ),
      (t('info_done'), [if (percentConverted != null) '${percentConverted.round()} %']),
    ],
  ];
  return [
    for (final (label, facts) in rows)
      if (facts.nonNulls.isNotEmpty) (label, facts.nonNulls.map(_keepTogether).join('  ·  ')),
  ];
}

/// A number stays in one line with its unit.
String _keepTogether(String fact) => fact.startsWith(RegExp('[0-9]')) ? fact.replaceAll(' ', '\u00a0') : fact;

String? _describeDelivery(PlaybackState state, TranscodingInfo? conversion) => switch (state.method) {
  PlayMethod.directPlay => switch (state.copy?.isPictureKept) {
    null => t('info_original'),
    true => t('info_repackaged'),
    false => t('info_picture_converted'),
  },
  null => null,
  _ when conversion == null => null,
  _ when conversion.isVideoDirect != true => t('info_picture_converted'),
  _ => conversion.isAudioDirect ?? false ? t('info_repackaged') : t('info_audio_converted'),
};

String? _describeSize(int? width, int? height) => width == null || height == null ? null : '$width × $height';

/// `23.976 fps`, but `25 fps`.
String _describeRate(double rate) => '${formatShort(rate, decimals: 3)} fps';

/// `ContainerNotSupported` as `Container not supported`. The server has no texts of its own for these. It speaks of an
/// error whenever the original file was not asked for, whatever the reason was.
String _describeReason(TranscodeReason reason) => reason == TranscodeReason.directPlayError
    ? t('info_reason_asked')
    : reason.value.replaceAllMapped(RegExp('(?<=[a-z])[A-Z]'), (match) => ' ${match[0]!.toLowerCase()}');
