import 'dart:async';
import 'dart:convert';

import 'package:cast/cast.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../accounts/account.dart';
import '../constants.dart';
import '../library/item_facts.dart';
import '../observable.dart';
import '../ports.dart';
import 'cast_address.dart';
import 'cast_link.dart';
import 'cast_news.dart';
import 'cast_page.dart';
import 'cast_server.dart';
import 'cast_sign_in.dart';
import 'cast_stage.dart';
import 'remote_link.dart';

/// The way from this device to Chromecasts. Whoever opens a line gets one of its own.
typedef CastReach = ({Ways ways, Future<CastLine> Function(CastNeighbour device) open});

/// What was sent to a Chromecast, to go on with it from here after the app was gone.
class _Kept {
  const _Kept(
    this.device, {
    required this.sent,
    required this.page,
    required this.bitrate,
    required this.isTrusted,
    this.isLeft = false,
  });

  final CastNeighbour device;
  final CastSent sent;
  final String page;
  final int bitrate;

  /// Whether the person wants it there although the device could not show that it is real.
  final bool isTrusted;

  /// Whether the person chose to play elsewhere, so that nothing goes there again before they choose it.
  final bool isLeft;

  static _Kept? read(String? text) {
    if (text == null) {
      return null;
    }

    final json = jsonDecode(text) as Json;
    return _Kept(
      (
        id: json['id']! as String,
        name: json['name']! as String,
        model: json['model']! as String,
        address: json['address']! as String,
        port: json['port']! as int,
        hasPicture: json['hasPicture']! as bool,
      ),
      sent: CastSent(
        [for (final id in (json['items']! as List).cast<String>()) BaseItemDto.of(id: id)],
        index: json['index'] as int? ?? 0,
        from: (json['from'] as int? ?? 0).ticks,
        sourceId: json['source'] as String?,
        conversion: json['conversion'] as String?,
      ),
      page: json['page']! as String,
      bitrate: json['bitrate']! as int,
      isTrusted: json['isTrusted']! as bool,
      isLeft: json['isLeft'] == true,
    );
  }

  _Kept get asLeft => _Kept(device, sent: sent, page: page, bitrate: bitrate, isTrusted: isTrusted, isLeft: true);

  String write() => jsonEncode({
    'id': device.id,
    'name': device.name,
    'model': device.model,
    'address': device.address,
    'port': device.port,
    'hasPicture': device.hasPicture,
    'items': [for (final item in sent.items) item.id],
    'index': sent.index,
    'from': sent.from.inTicks,
    'source': ?sent.sourceId,
    'conversion': ?sent.conversion,
    'page': page,
    'bitrate': bitrate,
    'isTrusted': isTrusted,
    if (isLeft) 'isLeft': true,
  });
}

/// One time that a device is used.
class _Cast {
  _Cast(this.device, {required this.page, this.mayTrust}) : isShown = mayTrust != null;

  _Cast.again(_Kept kept)
    : device = kept.device,
      page = kept.page,
      bitrate = kept.bitrate,
      isTrusted = kept.isTrusted,
      isShown = false;

  final CastNeighbour device;
  final String page;

  /// Asks the person, once and not out of the blue when a line comes back. Null when nobody is there to answer.
  Future<bool> Function()? mayTrust;
  bool isTrusted = false;
  bool isDeclined = false;

  /// See [_Kept.isLeft]. The page may still be told something after that.
  bool isLeft = false;

  /// Whether anybody waits for it, and wants to know how it goes.
  bool isShown;

  /// As the device gets to it.
  Uri? server;

  /// The most that it may get, in bits per second.
  int? bitrate;
}

/// The Chromecast that somebody plays on from here. There is one at a time.
class Casts {
  /// [open] makes a line to a device. [findBitrate] tells the most that it may get in bits per second, null when nobody
  /// has chosen that, and [findPage] which page the server wants to be there. [check] looks at what a device shows of
  /// itself.
  Casts({
    required this.isOn,
    required JellyfinClient client,
    required Account account,
    required CastSignIn signIn,
    required CastAddress address,
    required KeyValueStore store,
    required Future<CastLine> Function(CastNeighbour device) open,
    required Future<int?> Function() findBitrate,
    required String? Function() findPage,
    required ProofFinding Function(DeviceProof proof) check,
    required Duration Function() steady,
    required Logger logger,
  }) : _client = client,
       _account = account,
       _server = CastServer(client: client, userId: account.userId, logger: logger),
       _signIn = signIn,
       _address = address,
       _store = store,
       _open = open,
       _findBitrate = findBitrate,
       _findPage = findPage,
       _check = check,
       _steady = steady,
       _logger = logger;

  /// Whether the person of this device wants any of it. Otherwise nothing here gets to a Chromecast, whatever is asked.
  final Observable<bool> isOn;
  final JellyfinClient _client;
  final Account _account;
  final CastServer _server;
  final CastSignIn _signIn;
  final CastAddress _address;
  final KeyValueStore _store;
  final Future<CastLine> Function(CastNeighbour device) _open;
  final Future<int?> Function() _findBitrate;
  final String? Function() _findPage;
  final ProofFinding Function(DeviceProof proof) _check;
  final Duration Function() _steady;
  final Logger _logger;

  /// How it goes with the device that was chosen last. A trouble stays here until something else is chosen, and there is
  /// nothing here when nothing is under way.
  final news = Observable<CastNews?>(null);

  /// The last one, which may still be on its way out.
  CastLink? _link;
  _Cast? _cast;
  int _turns = 0;

  /// The one that the sign-in for devices belongs to, and that ends it.
  _Cast? _letIn;

  /// Below the name of the person, so it goes when they do.
  String get _key => '${_account.id}/castDevice';

  /// Gets [device] ready to play for this person, and goes on with what they have on there already. [mayTrust] asks them
  /// whether to play there although it cannot show that it is real. Null when nothing came of it, and then [news] says
  /// why.
  Future<CastLink?> open(CastNeighbour device, {required Future<bool> Function() mayTrust}) async {
    if (!isOn.value) {
      return null;
    }

    final askedAt = _steady();
    final cast = _Cast(device, page: _findPage() ?? jellyfinCastPage, mayTrust: mayTrust);
    news.value = CastNews(device, step: CastStep.connecting);
    final link = await _enter(cast);
    if (link == null) {
      return null;
    }

    try {
      if (!await _reach(link, cast)) {
        _abandon(link, cast, 'Only this device gets to the server', CastTrouble.outOfReach);
        return null;
      }

      if (!await _join(link, cast)) {
        await _launch(link, cast);
      }
      return link..askedAt = askedAt;
    } on CastException catch (error) {
      _abandon(link, cast, error, cast.isDeclined ? null : CastTrouble.unanswered);
    } on RequestRejected catch (error) {
      _abandon(link, cast, error, error.isUnauthorized ? CastTrouble.signedOut : CastTrouble.serverAway);
    } on Exception catch (error) {
      // It may also be that something else answers for the server.
      _abandon(link, cast, error, CastTrouble.serverAway);
    }
    return null;
  }

  /// Goes on with what this person left playing on a device, and starts nothing there. Null when it is over, and when the
  /// device does not answer. Nobody has asked for it, so there is no news of that. [patience] is how long the next of
  /// several titles may take to begin.
  Future<CastLink?> rejoin({Duration patience = remoteGapLimit}) async {
    final kept = _Kept.read(_store.read(_key));
    return kept == null || kept.isLeft ? null : _rejoin(kept, patience: patience);
  }

  /// An idle page there goes only when somebody [isAsking], however this ends.
  Future<CastLink?> _rejoin(_Kept kept, {required Duration patience, bool isAsking = false}) async {
    if (!isOn.value || _signIn.token == null) {
      return null;
    }

    final cast = _Cast.again(kept);
    final link = await _enter(cast, isPageKept: !isAsking);
    if (link == null) {
      return null;
    }

    try {
      if (await _reach(link, cast) && await _join(link, cast, patience: patience)) {
        cast.isShown = true;
        return link..isPageKept = false;
      }

      // In another network there may be another device at its address.
      final isOver = await _server.isOn() == false;
      _letIn = isOver && !link.isLeft ? cast : _letIn;
    } on CastException catch (error) {
      _logger.debug('Could not get back to the Chromecast: $error');
    }
    link.close();
    return null;
  }

  /// Lets go of the device. What plays there plays on. When it [isChosen], [rejoin] does not go back there.
  void leave({bool isChosen = false}) {
    _turns++;
    _link?.close();
    news.value = null;
    if (isChosen) {
      _cast?.isLeft = true;
      final kept = _Kept.read(_store.read(_key));
      kept == null || kept.isLeft ? null : unawaited(_store.write(_key, kept.asLeft.write()));
    }
  }

  /// Nobody sees or hears anything of it for a while, and the program may stand still. What is there stays, without a line.
  Future<void> rest() async => await _link?.rest();

  void wake() => _link?.wake();

  /// Ends what plays there for this person, and then the sign-in of the device. That has to come before their own ends:
  /// the page tells the server where the film stopped, and has no other where the server makes none.
  Future<void> signOut() async {
    final open = _link;
    final kept = _Kept.read(_store.read(_key));
    final link = open != null && !open.isLeft
        ? open
        : kept == null
        ? null
        : await _rejoin(kept, patience: Duration.zero, isAsking: true);
    try {
      await link?.control(PlaystateCommand.stop);
    } on RemoteLinkFailed catch (error) {
      _logger.debug('Could not stop the Chromecast: $error');
    }
    leave();
    await link?.leave();
    await _signIn.end();
  }

  /// A new one in place of the last. Null when yet another was chosen before that was gone.
  Future<CastLink?> _enter(_Cast cast, {bool isPageKept = false}) async {
    final turn = ++_turns;
    final last = _link;
    if (last?.device.id != cast.device.id) {
      last?.stage.callOff();
    }
    // Nobody waits longer for a device that hangs.
    await last?.leave().timeout(castReportLimit + castStopLimit, onTimeout: () {});
    if (turn != _turns) {
      return null;
    }

    if (last?.device.id == cast.device.id) {
      // Its page may still be on its way. That is for the new one now, and not to be ended.
      last!.stage.leave();
    }
    _cast = cast;
    return _link = _create(cast)..isPageKept = isPageKept;
  }

  CastLink _create(_Cast cast) {
    late final CastLink link;
    return link = CastLink(
      device: cast.device,
      openStage: ({required onSaid, required onChanged}) => CastStage(
        open: () => _open(cast.device),
        vouch: (device) => _vouch(device, cast),
        page: cast.page,
        onSaid: onSaid,
        onChanged: onChanged,
        steady: _steady,
        logger: _logger,
      ),
      server: _server,
      onStep: (step) => _tell(link, cast, step: step),
      onTrouble: (trouble) => _tell(link, cast, trouble: trouble),
      // One that took too long to leave has lost its place to another.
      onSent: (sent) => link == _link ? unawaited(_keep(cast, sent)) : null,
      onLeft: ({required isDone}) => isDone && cast == _letIn ? _forget() : Future.value(),
      steady: _steady,
      logger: _logger,
    );
  }

  void _tell(CastLink link, _Cast cast, {CastStep? step, CastTrouble? trouble}) {
    final last = news.value;
    final isKnown = trouble == null && last?.device.id == cast.device.id && last?.step == step;
    // Whoever has left wants to hear nothing more, except why it let go by itself.
    final isWanted = link == _link && (!link.isLeft || trouble == CastTrouble.gone);
    if (isWanted && cast.isShown && !isKnown) {
      news.value = CastNews(cast.device, step: step, trouble: trouble, server: cast.server);
    }
  }

  void _abandon(CastLink link, _Cast cast, Object reason, CastTrouble? trouble) {
    _logger.debug('Could not play on the Chromecast: $reason');
    if (link == _link && !link.isLeft) {
      news.value = trouble == null ? null : CastNews(cast.device, trouble: trouble, server: cast.server);
    }
    link.close();
  }

  /// Makes the line, and finds out how the device gets to the server. Returns whether it does at all.
  Future<bool> _reach(CastLink link, _Cast cast) async {
    final server = _address.find(_client.baseUrl, serverId: _account.serverId, device: cast.device.address)..ignore();
    final bitrate = (cast.bitrate == null ? _findBitrate() : Future.value(cast.bitrate))..ignore();
    await link.stage.open();
    final found = await server;
    cast
      ..server = found ?? _client.baseUrl
      ..bitrate = await bitrate ?? castBitrate;
    link.sender = _speakFor(cast, _signIn.token!);
    return found != null;
  }

  CastSender _speakFor(_Cast cast, String token) => CastSender(
    server: cast.server!,
    serverId: _account.serverId,
    userId: _account.userId,
    token: token,
    device: cast.device.name,
    deviceId: findCastId(cast.device.name) ?? _signIn.deviceId,
    bitrate: cast.bitrate!,
  );

  /// Goes on with what was sent there before. Returns whether that is still on.
  Future<bool> _join(CastLink link, _Cast cast, {Duration patience = Duration.zero}) async {
    final kept = _Kept.read(_store.read(_key));
    if (kept == null || kept.device.id != cast.device.id) {
      return false;
    }

    cast.isTrusted |= kept.isTrusted;
    if (!await link.join(kept.sent, patience: patience)) {
      return false;
    }

    await link.stage.vouch();
    _letIn = cast;
    await link.greet();
    return true;
  }

  Future<void> _launch(CastLink link, _Cast cast) async {
    _tell(link, cast, step: CastStep.starting);
    // It takes seconds until the page is there, and nobody has told it anything until then.
    final launching = link.launch()..ignore();
    await link.stage.vouch();
    if (link.isLeft) {
      // Nobody would end the sign-in.
      throw const CastLineOver(LineEnd.left);
    }

    _letIn = cast;
    link.sender = _speakFor(cast, await _signIn.renew(name: cast.device.name));
    await launching;
  }

  /// Throws when [device] may not be told anything.
  Future<void> _vouch(CastDevice device, _Cast cast) async {
    final ask = cast.mayTrust;
    cast.mayTrust = null;
    final doubt = cast.isTrusted ? null : await _findDoubt(device);
    if (doubt == null) {
      return;
    }

    _logger.debug('A Chromecast does not show that it is real: $doubt');
    final answer = await Future.any<bool?>([ask?.call() ?? Future.value(false), device.line.ended.then((_) => null)]);
    if (answer == null) {
      throw CastLineOver(await device.line.ended);
    }

    cast
      ..isTrusted = answer
      ..isDeclined = !answer;
    if (!answer) {
      throw CastRefused(doubt);
    }
  }

  /// Null when the device is one of Google's makers. Theirs stay real when their certificates have run out.
  Future<String?> _findDoubt(CastDevice device) async {
    try {
      final finding = _check(await device.askForProof());
      return finding == ProofFinding.genuine || finding == ProofFinding.outdated ? null : finding.name;
    } on CastRefused catch (error) {
      return '$error';
    }
  }

  Future<void> _keep(_Cast cast, CastSent sent) => _store.write(
    _key,
    _Kept(
      cast.device,
      sent: sent,
      page: cast.page,
      bitrate: cast.bitrate!,
      isTrusted: cast.isTrusted,
      isLeft: cast.isLeft,
    ).write(),
  );

  Future<void> _forget() async {
    await _store.write(_key, null);
    await _signIn.end();
  }
}
