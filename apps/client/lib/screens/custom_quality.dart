import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';

import '../components/button_tiles.dart';
import '../components/option_menu.dart';
import '../components/panel.dart';
import '../components/room.dart';
import '../components/room_text.dart';
import '../components/section_column.dart';
import '../components/sheet.dart';
import '../components/single_stop.dart';
import '../components/steady_height.dart';
import '../components/step_row.dart';
import '../constants.dart';
import '../format.dart';
import '../i18n.dart';
import '../input/hands.dart';
import '../input/remote.dart';
import '../quality_words.dart';
import '../scope.dart';
import '../theme.dart';
import 'bitrate_entry.dart';

/// Lets somebody put a quality together, beginning with [start]: see [beginCustom]. Returns null when they change their
/// mind, and never one that is empty.
///
/// The [codecs] are those that this device plays in what a server sends, and [findSwitchedOff] says which of them the
/// owner of the server has switched off. A moment after each change [foretell] says what comes of it, one sentence each,
/// such as [describeForecast] makes them, or none where nobody knows. Without one the page says what holds for every title.
/// Neither may show anything but an [Exception] when it fails.
///
/// Whoever [isReady] only has to say yes to what they had before.
Future<CustomQuality?> putQualityTogether(
  BuildContext context, {
  required CustomQuality start,
  required List<String> codecs,
  Future<Set<String>> Function()? findSwitchedOff,
  Future<List<String>> Function(Quality quality)? foretell,
  bool isReady = false,
}) => Navigator.of(context).push(
  OverRoute(
    (_) => _CustomPage(
      start: start,
      codecs: codecs,
      findSwitchedOff: findSwitchedOff,
      foretell: foretell,
      isReady: isReady && !start.isEmpty,
    ),
    from: context,
  ),
);

class _CustomPage extends StatefulWidget {
  const _CustomPage({
    required this.start,
    required this.codecs,
    required this.findSwitchedOff,
    required this.foretell,
    required this.isReady,
  });

  final CustomQuality start;
  final List<String> codecs;
  final Future<Set<String>> Function()? findSwitchedOff;
  final Future<List<String>> Function(Quality quality)? foretell;
  final bool isReady;

  @override
  State<_CustomPage> createState() => _CustomPageState();
}

class _CustomPageState extends State<_CustomPage> {
  final _rows = FocusNode();
  final _button = FocusNode();
  late final Logger _logger;
  late CustomQuality _custom = widget.start;
  Set<String> _switchedOff = const {};

  /// What comes of it. Null while nobody has said so yet, and empty when nobody knows.
  List<String>? _forecast;
  Timer? _pause;

  /// The automatic one comes first. One from before stays, even if this device does not play it any more.
  late final List<String?> _codecs = [
    null,
    ...widget.codecs,
    if (!widget.codecs.contains(_custom.codec)) ?_custom.codec,
  ];
  static const _lastRow = 'bitrate';
  static final List<int?> _lines = [...lineSteps.reversed, null];

  @override
  void initState() {
    super.initState();
    // The server can still fail once the page is gone.
    _logger = ServicesScope.of(context).logger;
    unawaited(_findSwitchedOff());
    unawaited(_foretell());
  }

  @override
  void dispose() {
    _pause?.cancel();
    _rows.dispose();
    _button.dispose();
    super.dispose();
  }

  Future<void> _findSwitchedOff() async {
    try {
      final switchedOff = await widget.findSwitchedOff?.call();
      if (mounted && switchedOff != null) {
        setState(() => _switchedOff = switchedOff);
      }
    } on Exception catch (error) {
      _logger.debug('Nobody knows which codecs are switched off: $error');
    }
  }

  Future<void> _foretell() async {
    final (foretell, custom) = (widget.foretell, _custom);
    if (foretell == null || custom.isEmpty) {
      return;
    }

    List<String> forecast;
    try {
      forecast = await foretell(Quality.custom(custom));
    } on Exception catch (error) {
      _logger.debug('Nobody knows what comes of $custom: $error');
      forecast = const [];
    }
    if (mounted && custom == _custom) {
      setState(() => _forecast = forecast);
    }
  }

  void _change({String? Function()? codec, int? Function()? lines, int? Function()? most}) {
    final before = _custom;
    final custom = CustomQuality(
      codec: codec == null ? before.codec : codec(),
      lines: lines == null ? before.lines : lines(),
      most: most == null ? before.most : most(),
    );
    if (custom == before) {
      return;
    }

    setState(() {
      _custom = custom;
      _forecast = null;
    });
    _pause?.cancel();
    _pause = Timer(forecastPause, () => unawaited(_foretell()));
  }

  void _use() => Navigator.of(context).pop(_custom);

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.up when _button.hasFocus => _rows,
      RemoteKey.down when _rows.hasFocus && !_custom.isEmpty => _button,
      _ => null,
    };
    next?.requestFocus();
    return next != null;
  }

  @override
  Widget build(BuildContext context) => RemoteArea(
    canFocus: false,
    onPress: _onPress,
    child: Panel(
      title: t('custom_quality'),
      foot: _custom.isEmpty ? null : _buildButton(),
      child: SectionColumn(
        firstNode: _rows,
        startId: widget.isReady ? _lastRow : null,
        isAutofocused: !widget.isReady,
        isOpenEnded: true,
        sections: [
          _row(
            t('info_codec'),
            _codecs,
            () => _custom.codec,
            describe: _describeCodec,
            about: _explainCodec,
            onChoose: (codec) => _change(codec: () => codec),
          ),
          _row(
            t('info_resolution'),
            _lines,
            () => _custom.lines,
            describe: (lines) => lines == null ? t('as_the_file') : formatLines(lines),
            about: (lines) => t(lines == null ? 'resolution_kept' : 'resolution_most'),
            onChoose: (lines) => _change(lines: () => lines),
          ),
          Section.flowing(id: 'bitrate', isRow: true, builder: (node, {required isAutofocused}) => _buildBitrate(node)),
          Section.flowing(id: 'forecast', canFocus: false, builder: (_, {required isAutofocused}) => _buildForecast()),
        ],
      ),
    ),
  );

  String _describeCodec(String? codec) => codec == null ? t('automatic') : formatCodec(codec);

  String _explainCodec(String? codec) => switch (codec) {
    null => t('codec_automatic'),
    _ when _switchedOff.contains(codec) => t('codec_switched_off'),
    'hevc' => t('codec_hevc'),
    'av1' => t('codec_av1'),
    _ => t('codec_h264'),
  };

  /// The [current] choice is another one with every press, and several can come before the next frame.
  Section _row<T extends Object>(
    String label,
    List<T?> choices,
    T? Function() current, {
    required String Function(T? choice) describe,
    required String Function(T? choice) about,
    required ValueChanged<T?> onChoose,
  }) {
    int stepTo(int steps) => choices.indexOf(current()) + steps;
    final last = choices.length - 1;
    return Section.flowing(
      id: label,
      isRow: true,
      builder: (node, {required isAutofocused}) => StepRow(
        focusNode: node,
        isAutofocused: isAutofocused,
        label: label,
        valueAt: (steps) => switch (stepTo(steps)) {
          < 0 => null,
          final int other => other > last ? null : describe(choices[other]),
        },
        about: about(current()),
        onStep: (steps) => onChoose(choices[stepTo(steps).clamp(0, last)]),
        onOpen: () => unawaited(_open(label, choices, current(), describe: describe, about: about, onChoose: onChoose)),
      ),
    );
  }

  Future<void> _open<T extends Object>(
    String label,
    List<T?> choices,
    T? current, {
    required String Function(T? choice) describe,
    required String Function(T? choice) about,
    required ValueChanged<T?> onChoose,
  }) async {
    final chosen = await showOptions(
      context,
      title: label,
      // A choice can be null, and so is what comes of going back.
      selected: (current,),
      options: [for (final choice in choices) Option(value: (choice,), label: describe(choice), detail: about(choice))],
    );
    if (chosen != null && mounted) {
      onChoose(chosen.value.$1);
    }
  }

  static String _describeBitrate(int? most) => most == null ? t('as_the_file') : formatBitrate(most);

  Widget _buildBitrate(FocusNode node) {
    final most = _custom.most;
    int? stepTo(int steps) => stepBitrate(_custom.most, by: steps);
    return StepRow(
      focusNode: node,
      label: t('info_bitrate'),
      valueAt: (steps) => switch (stepTo(steps)) {
        _ when steps == 0 => _describeBitrate(most),
        final other => other == _custom.most ? null : _describeBitrate(other),
      },
      about: most == null ? t('bitrate_kept') : describeHour(most),
      onStep: (steps) => _change(most: () => stepTo(steps)),
      onOpen: () => unawaited(_enterBitrate()),
      onNumber: (digit) => unawaited(_enterBitrate(first: digit)),
    );
  }

  Future<void> _enterBitrate({String first = ''}) async {
    final bitrate = await enterBitrate(context, first: first);
    if (bitrate != null && mounted) {
      _change(most: () => bitrate);
    }
  }

  Widget _buildForecast() {
    final [main, ...others] = switch (_forecast) {
      _ when _custom.isEmpty => [t('custom_empty')],
      _ when widget.foretell == null => [
        t('custom_general'),
        if (_custom.codec case final String codec when _switchedOff.contains(codec)) ...[
          t('codec_off', {'codec': formatCodec(codec)}),
          if (SessionScope.of(context).profile.isAdministrator) t('gap_codec_where'),
        ],
      ],
      [] => [t('custom_silent')],
      final List<String> forecast => forecast,
      null => [t('custom_asking')],
    };
    return Semantics(
      liveRegion: true,
      // On a phone the page is as high as what it says, and the arrows would run away from under a finger.
      child: SteadyHeight(
        child: Container(
          constraints: BoxConstraints(
            minHeight: Room.of(context).isNarrow ? forecastHeight * RoomText.growthOf(context) : 0,
          ),
          padding: const EdgeInsets.fromLTRB(OptionRow.inset, 14, OptionRow.inset, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(main, style: TextStyles.body.copyWith(color: _forecast == null ? Palette.textMuted : Palette.text)),
              for (final other in others) Text(other, style: TextStyles.small),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildButton() => SingleStop(
    focusNode: _button,
    isAutofocused: widget.isReady,
    onSelect: _use,
    builder: (context, {required isFocused}) =>
        BroadButton(label: t('custom_use'), isFocused: isFocused || Hands.areFingers(context)),
  );
}
