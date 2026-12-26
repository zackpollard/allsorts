import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/button_tiles.dart';
import '../../components/dialog.dart';
import '../../components/load_view.dart';
import '../../components/option_menu.dart';
import '../../components/panel.dart';
import '../../components/quiet_panel.dart';
import '../../components/section_column.dart';
import '../../components/sheet.dart';
import '../../components/single_stop.dart';
import '../../components/toasts.dart';
import '../../constants.dart';
import '../../download_words.dart';
import '../../format.dart';
import '../../i18n.dart';
import '../../icons.dart';
import '../../input/hands.dart';
import '../../input/remote.dart';
import '../../scope.dart';
import '../../theme.dart';
import '../track_options.dart';

/// Whether the person in [session] may have [item] on this device. The server says it of titles alone, and of an album or
/// a season always no.
bool mayTakeAlong(Session session, BaseItemDto item) =>
    session.here != null &&
    session.profile.canDownload &&
    item.canTakeAlong &&
    (item.isHolder || (item.canDownload ?? true));

/// Takes [items] along on this device, several where people chose them in a list. Whoever has something to choose or to
/// know first is asked in a sheet, and otherwise one tap is enough. Returns whether they are on their way then.
Future<bool> takeAlong(BuildContext context, List<BaseItemDto> items) {
  final here = SessionScope.of(context).here!;
  return switch (items) {
    [final only] when only.type == BaseItemKind.series => _chooseEpisodes(context, only),
    [final only] => _takeAs(context, only, DownloadKind.of(only)),
    _ => _take(context, () => here.lookAll(items)),
  };
}

/// Takes [item] away from this device again, with all that was chosen with it, once somebody has said so twice. Where only
/// some [titles] of it were, it is those.
Future<void> removeFromHere(BuildContext context, BaseItemDto item, {List<BaseItemDto>? titles}) async {
  final here = SessionScope.of(context).here!;
  final isMeant = await confirm(
    context,
    question: t('download_remove_title', {'name': nameDownload(item)}),
    detail: t('download_remove_detail'),
    yes: t('remove'),
  );
  if (!isMeant) {
    return;
  }

  final own = [...here.wishes.where((wish) => wish.item.id == item.id)];
  if (own.isEmpty) {
    return here.removeTitles({
      for (final title in titles ?? [item]) title.id!,
    });
  }

  for (final wish in own) {
    await here.remove(wish);
  }
}

/// Of a series, those that come next, or one season.
Future<bool> _chooseEpisodes(BuildContext context, BaseItemDto series) async {
  final Session(:library, :here) = SessionScope.of(context);
  final logger = ServicesScope.of(context).logger;
  final hasNext = here!.wishes.any((wish) => wish.kind == DownloadKind.next && wish.item.id == series.id);
  final next = [
    if (!hasNext)
      Option<BaseItemDto?>(
        value: null,
        label: t('download_next', {'count': nextEpisodeCount}),
        detail: t('download_next_about'),
      ),
  ];
  Future<List<Option<BaseItemDto?>>> findSeasons() async {
    try {
      final seasons = await library.getSeasons(series.id!);
      return [
        ...next,
        for (final season in seasons)
          Option(
            value: season,
            label: season.name ?? '',
            detail: switch (season.childCount) {
              final int count => plural('episode_count', count),
              null => null,
            },
          ),
      ];
    } on Exception catch (error) {
      logger.debug('No seasons to take along: $error');
      return next;
    }
  }

  final chosen = await showOptions(context, title: t('download'), options: next, update: findSeasons());
  if (chosen == null || !context.mounted) {
    return false;
  }

  return switch (chosen.value) {
    final BaseItemDto season => _takeAs(context, season, DownloadKind.whole),
    null => _takeAs(context, series, DownloadKind.next),
  };
}

/// Asks the server what there is to take, each of what somebody wants by itself.
typedef _Look = Future<List<DownloadOffer>> Function();

Future<bool> _takeAs(BuildContext context, BaseItemDto item, DownloadKind kind) {
  final here = SessionScope.of(context).here!;
  return _take(context, () async => [await here.look(item, kind)]);
}

Future<bool> _take(BuildContext context, _Look look) async {
  final session = SessionScope.of(context);
  final services = ServicesScope.of(context);
  final asked = look();
  try {
    // A server that takes longer than a moment has time to be seen thinking.
    final offers = await asked.timeout(offerPatience);
    if (!_hasToAsk(offers, services)) {
      return await _add(services, session, offers);
    }
  } on Exception catch (error) {
    // The sheet says what is wrong.
    services.logger.debug('No quick answer to a download: $error');
  }
  if (!context.mounted) {
    asked.ignore();
    return false;
  }

  return await Navigator.of(context).push(OverRoute<bool>((_) => _OfferSheet(look, first: asked), from: context)) ??
      false;
}

bool _isCostly(Services services) => services.platform.network?.way.value.kind == NetworkKind.costly;

bool _hasToAsk(List<DownloadOffer> offers, Services services) {
  final offer = DownloadOffer.sumUp(offers);
  final files = offer.titles.length == 1 ? offer.titles.single.files : const <TitleFile>[];
  final chosen = chooseFile(files);
  return !offer.isAllowed ||
      offer.unplayableCount > 0 ||
      offer.size > offer.room ||
      files.where((file) => file.canCome).length > 1 ||
      (chosen?.sounds.length ?? 0) > 1 ||
      offer.titles.any((title) => _losesPicture(chooseFile(title.files))) ||
      _hasNext(offers) ||
      (_isCostly(services) && !services.preferences.downloadsMayCost.value);
}

/// Whether something is meant that nobody has said: of a series that was chosen among others, the next episodes.
bool _hasNext(List<DownloadOffer> offers) =>
    offers.length > 1 && offers.any((offer) => offer.kind == DownloadKind.next);

/// Whether the server converts the picture for this device.
bool _losesPicture(TitleFile? file) => !(file?.copy?.isPictureKept ?? true);

Future<bool> _add(
  Services services,
  Session session,
  List<DownloadOffer> offers, {
  TitleFile? file,
  int? audioIndex,
  bool? mayCost,
}) async {
  final name = switch (offers) {
    [final only] => nameDownload(only.holder ?? only.titles.first.item),
    _ => plural('titles', offers.length),
  };
  try {
    for (final offer in offers) {
      await session.here!.add(offer, file: file?.source, audioIndex: audioIndex, mayCost: mayCost);
    }
    services.toasts.show(Toast(name, title: t('download_begins'), icon: AppIcons.download, subject: 'download'));
    unawaited(services.platform.titles?.askToShow());
    return true;
  } on NoRoomLeft {
    services.toasts.show(Toast(t('download_no_room'), title: name, icon: AppIcons.error, subject: 'download'));
    return false;
  }
}

/// What taking something along means, and what there is to choose about it.
class _OfferSheet extends StatefulWidget {
  const _OfferSheet(this.look, {required this.first});

  final _Look look;

  /// What the server was asked already.
  final Future<List<DownloadOffer>> first;

  @override
  State<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends State<_OfferSheet> {
  final _list = FocusNode();
  final _button = FocusNode();
  late final Session _session = SessionScope.of(context);
  late final Services _services = ServicesScope.of(context);

  /// Null for as long as nobody has chosen that for this alone.
  bool? _ownMayCost;
  var _offers = const <DownloadOffer>[];

  /// All of them as one. Null until the server has said what there is.
  DownloadOffer? _offer;
  Object? _error;

  /// The version that was chosen, and the sound of the copy of it. Null for what is taken without a choice.
  TitleFile? _file;
  int? _audioIndex;
  bool _isAdding = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load(widget.first));
  }

  @override
  void dispose() {
    _list.dispose();
    _button.dispose();
    super.dispose();
  }

  Future<void> _load(Future<List<DownloadOffer>> asked) async {
    try {
      final offers = await asked;
      if (mounted) {
        setState(() {
          _offers = offers;
          _offer = DownloadOffer.sumUp(offers);
        });
      }
    } on Exception catch (error, stack) {
      _services.logger.error('Nothing known of a download', error, stack);
      if (mounted) {
        setState(() => _error = error);
      }
    }
  }

  void _retry() {
    setState(() => _error = null);
    unawaited(_load(widget.look()));
  }

  /// Those of a title by itself.
  List<TitleFile> get _files => switch (_offer!.titles) {
    [final only] when _offers.length == 1 => only.files,
    _ => const [],
  };

  TitleFile? get _taken => _file ?? chooseFile(_files) ?? _files.where((file) => file.sounds.isNotEmpty).firstOrNull;

  int get _size => _file?.size ?? _offer!.size;

  bool get _mayCost => _ownMayCost ?? _services.preferences.downloadsMayCost.value;

  /// Whether there is anything to fetch as things stand.
  bool get _canCome {
    final offer = _offer!;
    return offer.isAllowed &&
        (offer.titles.length > 1
            ? offer.unplayableCount < offer.titles.length
            : (_taken?.canCome ?? false) || _audioIndex != null || offer.kind == DownloadKind.next);
  }

  Future<void> _start() async {
    if (_isAdding || !_canCome) {
      return;
    }

    setState(() => _isAdding = true);
    try {
      final isComing = await holdWhile(
        context,
        _add(_services, _session, _offers, file: _file, audioIndex: _audioIndex, mayCost: _ownMayCost),
      );
      if (mounted) {
        Navigator.of(context).pop(isComing);
      }
    } on Exception catch (error, stack) {
      _services.logger.error('Could not take something along', error, stack);
      if (mounted) {
        setState(() {
          _isAdding = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _chooseSound(TitleFile file) async {
    final chosen = await showOptions(
      context,
      title: t('audio'),
      selected: _audioIndex ?? file.copy?.audioIndex,
      options: [
        for (final option in trackOptions(
          _session,
          [...file.source.audioStreams.where((track) => file.sounds.contains(track.index))],
          selected: _audioIndex ?? file.copy?.audioIndex,
          isElsewhere: true,
        ))
          option,
      ],
    );
    if (chosen != null && mounted) {
      setState(() => _audioIndex = chosen.value);
    }
  }

  bool _onPress(RemotePress press) {
    final next = switch (press.key) {
      RemoteKey.up when _button.hasFocus => _list,
      RemoteKey.down when _list.hasFocus => _button,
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
      title: t('download'),
      foot: _offer != null && _error == null && _canCome ? _buildButton() : null,
      child: switch ((_error, _offer)) {
        (final error?, _) => ErrorPanel.of(
          error,
          message: error is PlaceGone ? t('download_card_missing') : null,
          onRetry: _retry,
        ),
        (_, null) => LoadingPanel(focusNode: _list),
        (_, final offer?) => _buildOffer(offer),
      },
    ),
  );

  Widget _buildButton() => SingleStop(
    focusNode: _button,
    isAutofocused: true,
    onSelect: () => unawaited(_start()),
    builder: (context, {required isFocused}) => BroadButton(
      icon: const Icon(AppIcons.download, size: 22),
      label: _size == 0
          ? t('download')
          : t(_isGuess ? 'download_size_about' : 'download_size', {'size': formatSize(_size)}),
      isFocused: isFocused || Hands.areFingers(context),
    ),
  );

  bool get _isGuess => _file == null ? _offer!.copyCount > 0 : _file!.copy != null;

  Widget _buildOffer(DownloadOffer offer) {
    final choices = [...(_files.length > 1 ? _files : const <TitleFile>[]).where((file) => file.canCome)];
    final taken = _taken;
    return SectionColumn(
      firstNode: _list,
      isAutofocused: false,
      isOpenEnded: true,
      sections: [
        if (choices.length > 1)
          for (final file in choices)
            optionSection(
              Option(value: file, label: file.source.name ?? '', detail: _describeFile(file)),
              id: file.source.id!,
              isTicked: file.source.id == taken?.source.id,
              onSelect: () => setState(() {
                _file = file;
                _audioIndex = null;
              }),
            ),
        if (taken != null && taken.sounds.length > 1)
          optionSection(
            Option(value: null, label: t('audio'), detail: _describeSound(taken), icon: AppIcons.audio),
            id: 'audio',
            onSelect: () => unawaited(_chooseSound(taken)),
          ),
        if (_services.platform.network != null)
          optionSection(
            Option(value: null, label: t('download_only_wifi'), detail: t(_mayCost ? 'off' : 'on')),
            id: 'wifi',
            isTicked: !_mayCost,
            onSelect: () => setState(() => _ownMayCost = !_mayCost),
          ),
        Section.flowing(
          id: 'notes',
          canFocus: false,
          builder: (_, {required isAutofocused}) => Padding(
            padding: const EdgeInsets.fromLTRB(OptionRow.inset, 12, OptionRow.inset, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [for (final note in _listNotes(offer)) Text(note, style: TextStyles.small)],
            ),
          ),
        ),
      ],
    );
  }

  static String _describeFile(TitleFile file) => [
    file.copy == null ? formatSize(file.size) : t('download_about', {'size': formatSize(file.size)}),
    ?file.source.audioStreams.firstOrNull?.displayTitle,
    if (file.copy == null) t('download_as_is'),
  ].join(' · ');

  String _describeSound(TitleFile file) {
    final index = _audioIndex ?? file.copy?.audioIndex;
    final track = file.source.audioStreams.where((track) => track.index == index).firstOrNull;
    return track == null ? t('download_choose_sound') : track.displayTitle ?? track.language ?? '$index';
  }

  /// What is worth knowing before.
  List<String> _listNotes(DownloadOffer offer) {
    final (missing, all) = (offer.unplayableCount, offer.titles.length);
    final copied = _file == null ? offer.titles.map((title) => chooseFile(title.files)) : [_file];
    final hasPictures = offer.titles.any((title) => shownKinds.contains(title.item.type));
    return [
      if (!offer.isAllowed)
        t('download_not_allowed_you')
      else if (missing > 0 && !(all == 1 && _taken != null)) ...[
        t(offer.refusal == CopyRefusal.notAllowed ? 'download_no_copies' : 'download_unplayable'),
        if (all > 1) t('download_left_out', {'missing': missing, 'count': all}),
      ] else if (offer.titles.isEmpty)
        t('download_nothing_next'),
      if (_hasNext(_offers)) t('download_series_next', {'count': nextEpisodeCount}),
      if (copied.any(_losesPicture))
        t('download_converted')
      else if (copied.any((file) => file?.copy != null))
        t('download_repackaged'),
      if (_isCostly(_services) && !_mayCost) t('download_waits_here'),
      _size > offer.room
          ? t('download_too_much', {'free': formatSize(offer.room.clamp(0, 1 << 62))})
          : t(hasPictures ? 'download_comes_along' : 'download_free_here', {'free': formatSize(offer.room)}),
    ];
  }
}
