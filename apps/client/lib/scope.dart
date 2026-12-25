import 'dart:async';
import 'dart:typed_data';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'components/toasts.dart';
import 'constants.dart';
import 'here_pictures.dart';
import 'i18n.dart';
import 'icons.dart';
import 'input/hands.dart';
import 'media_words.dart';
import 'platform/platform.dart';
import 'platform/screen_keeper.dart';

/// What the whole app shares, whoever is signed in.
class Services {
  Services({
    required this.platform,
    required this.logger,
    required this.journal,
    required this.transport,
    required this.createClient,
    required this.socketConnector,
    required this.files,
    this.releases,
    this.castReach,
    ApiTransport? requestsTransport,
  }) : requestsTransport = requestsTransport ?? transport {
    _lastPress = clock.steady;
    preferences = DevicePreferences(platform.store, use: platform.use)..timeZone.listen(_setTimeZone);
    if (preferences.timeZone.value.isNotEmpty) {
      _setTimeZone(preferences.timeZone.value);
    }
    final software = '${platform.software} $appVersion';
    shownRanges = ShownRanges(platform.store, software: software);
    refusedFiles = RefusedFiles(platform.store, software: software);
    idle = IdleWatch(
      limit: () => preferences.screensaverDelay,
      steady: () => clock.steady,
      // A window is one of many, and the screen belongs to the desktop, which has a screensaver of its own.
      canRest: () => platform.needsScreensaver,
      onFree: () => accounts.notePlayed(),
    );
    accounts = AccountStore(
      platform.store,
      use: platform.use,
      network: platform.network,
      isAskingWho: () => preferences.isAskingWho.value,
      now: clock.steadyNow,
      check: connector.check,
    )..lookAround();
    _servers = _findServers();
    _noteSecrets();
    accounts.all.listen((_) {
      _noteSecrets();
      _forgetServers();
    });
    platform.links?.begin((address) => guestRequest.value = DeviceRequest.tryParse(address) ?? guestRequest.value);
    journal
      ..now = now
      ..hidden = _findSecrets;
  }

  final ClientPlatform platform;
  final Logger logger;

  /// What a report to the server is made of.
  final Journal journal;
  final ApiTransport transport;

  /// What another app has opened in this one, until somebody is asked about it. See [GuestHost].
  final guestRequest = Observable<DeviceRequest?>(null);

  /// For the service that gets what is missing, whose clock may be another one than the server's.
  final ApiTransport requestsTransport;
  final ClientFactory createClient;
  final ApiSocketConnector socketConnector;
  final FileReader files;

  /// Null in a copy for development, which nobody replaces with a release.
  final ReleasePage? releases;

  /// Null where nothing plays on Chromecasts from here, as on a TV.
  final CastReach? castReach;

  /// Null where nothing is ever asked about new versions.
  late final NewVersions? versions = switch (releases) {
    final ReleasePage page => NewVersions(
      running: appVersion,
      store: platform.store,
      page: page,
      findWay: platform.findVersionWay,
      now: now,
      logger: logger,
    ),
    null => null,
  };
  late final clock = AppClock(platform.clock);
  late final connector = ServerConnector(transport, logger);

  /// Asks how someone wants to take titles along on this device, and sees to it. There are several where people chose them
  /// in a list. Null where nothing does that yet, and then nobody is offered it.
  void Function(BuildContext context, List<BaseItemDto> items)? takeAlong;

  late final PictureStore pictures = _openPictures();
  final playerTurns = PlayerTurns();
  late final screen = ScreenKeeper(platform);
  late final Hands? hands = platform.isNear ? Hands(platform.atHand.value) : null;
  final openStreams = OpenStreams();
  final _checking = <String>{};

  /// Whoever has opened the app has pressed something for that.
  late Duration _lastPress;

  /// Those that someone here is signed in on.
  late Set<String> _servers;

  /// Of everyone since the start, because what someone asked for may still fail after they have left.
  final _hosts = <String>{};
  final _tokens = <String?>{};
  late final AccountStore accounts;
  late final DevicePreferences preferences;
  late final ShownRanges shownRanges;
  late final RefusedFiles refusedFiles;
  late final subtitleShifts = SubtitleShifts(platform.store);
  late final requestsStore = RequestsStore(platform.store);

  /// A screen that was to be black does not light up for a message.
  late final toasts = Toasts(
    isQuiet: () => idle.isIdle.value && preferences.screensaver.value == ScreensaverKind.black,
  );

  /// Whether the TV stands there with nobody using it.
  late final IdleWatch idle;

  DateTime now() => clock.now();

  Duration get sinceLastPress => clock.steady - _lastPress;

  /// The last press counts from now on, because it has just brought the app back or goes on still.
  void renewPress() => _lastPress = clock.steady;

  void _noteSecrets() {
    for (final account in accounts.all.value) {
      _tokens.add(account.token);
      if (requestsStore.addressOf(account.serverId) case final url?) {
        _hosts.add(url.host);
        _tokens.add(requestsStore.cookieOf(account.id, url: url));
      }
    }
  }

  /// Reports are passed on, and where someone lives on the network is their business too.
  Map<Pattern, String> _findSecrets() => {
    for (final token in _tokens)
      if (token != null && token.isNotEmpty) token: '…',
    for (final host in {..._hosts, ...accounts.hosts}) serverNamed(host): 'server',
  };

  Set<String> _findServers() => {for (final account in accounts.all.value) account.serverId};

  /// Without anyone on a server its pictures are of no more use here, and nobody's business.
  void _forgetServers() {
    final servers = _findServers();
    for (final gone in _servers.difference(servers)) {
      unawaited(pictures.removeServer(gone));
      unawaited(requestsStore.forgetServer(gone));
    }
    _servers = servers;
  }

  void _setTimeZone(String name) => clock.setTimeZone(timeZones[name]);

  /// Someone at the TV pressed something, while [session] was on screen. Returns whether that only told that they are
  /// there: it took the screensaver away, or they have to say who they are first.
  bool noticePress(Session? session) {
    _lastPress = clock.steady;
    final isPlaying = idle.isHeldBack || (session?.player.isMoving ?? false);
    final isAsking = accounts.comeBack(Absence.idle, isPlaying: isPlaying);
    // Until the next press nobody knows.
    accounts.leave(Absence.idle);
    return idle.touch() || isAsking;
  }

  PictureStore _openPictures() {
    final pictures = platform.openPictures(now, addressesOf: (serverId) => accounts.addressesOf(serverId));
    return downloads == null
        ? pictures
        : HerePictures(pictures, read: _readPicture, isAway: () => findSession()?.isWithoutServer.value ?? false);
  }

  Future<Uint8List?> _readPicture(Uri uri) async {
    final name = findSession()?.here?.findCopy(uri);
    return name == null ? null : (await downloads!.read(name, start: 0, end: wholeFileLimit)).bytes;
  }

  /// What is on this device for its people. Null where nobody takes anything along.
  late final Downloads? downloads = switch (platform.titles) {
    final TitleKeeping keeping => _openDownloads(keeping),
    null => null,
  };

  Downloads _openDownloads(TitleKeeping keeping) {
    final folder = keeping.openFolder(findChosen: () => preferences.downloadPlace.value);
    return Downloads(
      accounts: accounts,
      newClient: createClient,
      folder: folder,
      fetcher: keeping.openFetcher(folder, now: now),
      store: platform.store,
      findCapabilities: () => platform.capabilities,
      device: preferences,
      logger: logger,
      now: now,
      findSound: (account, item, file) => switch (findSession()) {
        Session(account: Account(:final id), :final player) when id == account.id =>
          player.recallTracks(item, file).audioIndex ?? player.findSound(item, file),
        _ => null,
      },
    );
  }

  /// Of whoever is watching. [Running] says who that is.
  Session? Function() findSession = () => null;

  /// Everything of [account], who is watching from now on.
  Session openSession(Account account) => Session(account: account, client: _openClient(account), services: this);

  JellyfinClient _openClient(Account account) {
    final client = clientOf(account);
    return switch (downloads) {
      final Downloads downloads => HereClient(
        client: client,
        here: downloads.of(account),
        downloads: downloads,
        logger: logger,
        now: now,
      ),
      null => client,
    };
  }

  /// Asks the server of [account], wherever it is, in their name.
  JellyfinClient clientOf(Account account) =>
      createClient(accounts.addressesOf(account.serverId)!, token: account.token);

  /// How large everything is drawn while [session] is on screen, in percent. Where people are near that goes with the
  /// device.
  Observable<int> zoomOf(Session? session) =>
      platform.isNear ? preferences.zoom : session?.preferences.zoom ?? Observable(DisplayZoom.usual);

  /// How [account] wants to read. Null when nobody is signed in, which leaves it to the TV.
  ReadingPreferences? readingOf(Account? account) =>
      account == null ? null : ReadingPreferences(platform.store, account.id);

  /// What has to be done before the app ends, while [session] is on screen. A server or a disk that does not answer
  /// holds nobody for longer than [lastReportLimit].
  Future<void> leave(Session? session) => _finish(session).timeout(lastReportLimit, onTimeout: () {});

  Future<void> _finish(Session? session) async {
    await session?.leave();
    // Stopping writes something down as well, such as how far subtitles were moved.
    await platform.store.flush();
  }

  /// Ends a sign-in on the server too, but signs out here even when that fails. The server hears of it once it has
  /// back what it opened, which can take minutes for a channel that nobody waited for. [casts] are those of [account],
  /// when they are there already.
  Future<void> signOut(Account account, {Casts? casts}) async {
    final client = clientOf(account);
    final theirs = casts ?? Session(account: account, client: client, services: this).casts;
    // A page that nobody ends plays on and on.
    await theirs?.signOut().timeout(lastReportLimit, onTimeout: () {});
    if (!account.isSignedOut) {
      unawaited(
        openStreams
            .whenReturned(account.token)
            .then((_) => client.session.reportSessionEnded())
            .onError<Exception>((error, _) => logger.debug('Server did not end the session: $error')),
      );
    }
    endSeerrSession(account, transport: requestsTransport, store: requestsStore, logger: logger);
    await accounts.remove(account);
  }

  /// Notices when the server has ended a sign-in. The server also answers 401 to things someone may
  /// not do, so this asks about the sign-in itself.
  Future<void> checkSignIn(String token) async {
    final account = accounts.all.value.where((account) => account.token == token).firstOrNull;
    if (account == null || !_checking.add(token)) {
      return;
    }

    try {
      if (await _isRefused(account)) {
        toasts.show(Toast(t('signed_out_by_server', {'name': account.userName}), icon: AppIcons.signOut));
        await accounts.expire(token);
      }
    } on Exception catch (error) {
      logger.debug('Could not check the sign-in: $error');
    } finally {
      _checking.remove(token);
    }
  }

  /// Something else may have taken over the address, and nobody has signed in there. So this also asks who answers.
  Future<bool> _isRefused(Account account) async {
    final client = clientOf(account);
    try {
      await client.user.getCurrentUser();
      return false;
    } on RequestRejected catch (error) {
      return error.isUnauthorized && (await client.system.getPublicSystemInfo()).id == account.serverId;
    }
  }
}

/// What belongs to the person signed in.
class Session {
  Session({required this.account, required this.client, required Services services})
    : _services = services,
      library = Library(client: client, logger: services.logger);

  final Account account;
  final JellyfinClient client;
  final Library library;
  final Services _services;

  /// What this person has on this device. Null where nobody takes anything along.
  late final PersonDownloads? here = _services.downloads?.of(account);

  /// Whether they can only have that, because the server is out of reach. [DownloadKeeper] says so.
  final isWithoutServer = Observable(false);

  /// Files from here where there are any, and else from the server.
  late final FileReader files = switch (here) {
    final PersonDownloads here => HereFiles(files: _services.files, here: here, downloads: _services.downloads!),
    null => _services.files,
  };

  /// Whether someone else is watching by now, or nobody. The screens follow a moment later.
  bool get isOver => _services.accounts.active.value?.id != account.id;

  /// Whether this person is still on this device. If not, nothing of theirs may come back to it.
  bool _isKnown() => _services.accounts.find(account.id) != null;

  /// The server has to hear where they stopped while it still knows them.
  Future<void> signOut() async {
    await untilReported(player.close());
    await _services.signOut(account, casts: casts);
  }

  /// Stops what plays before the app ends, and the line to the server with it. A book that is open ends there, too.
  Future<void> leave() => Future.wait([untilReported(player.stop()), books.leave()]);

  /// Completes when the server knows that the player has stopped, or takes too long to hear it. A player that does not
  /// let go keeps nobody from leaving.
  Future<void> untilReported(Future<void> stop) async {
    await stop
        .onError<Exception>((error, stack) => _services.logger.error('Could not stop playing', error, stack))
        .then((_) => player.playback.reported)
        .timeout(lastReportLimit, onTimeout: () {});
  }

  /// What this person may do, and their settings on the server.
  late final profile = Profile(client: client, logger: _services.logger);

  /// Where the settings of this person are kept.
  late final settings = FollowingSettings(
    store: _services.platform.store,
    client: client,
    accountId: account.id,
    now: _services.now,
    isKnown: _isKnown,
    logger: _services.logger,
  );
  late final preferences = PersonPreferences(settings, account.id);

  late final own = OwnAccount(client: client, userId: account.userId);

  /// Where this person asks for what the library does not have.
  late final seerr = SeerrConnection(
    transport: _services.requestsTransport,
    store: _services.requestsStore,
    account: account,
    client: client,
    own: own,
    profile: profile,
    isKnown: _isKnown,
    logger: _services.logger,
  )..state.listen((_) => _services._noteSecrets());
  late final requests = Requests(
    connection: seerr,
    client: client,
    language: () => reading.value.local,
    now: _services.now,
    logger: _services.logger,
  );

  /// The rows of the page for looking around there. Kept so that they are still there when someone comes back to them.
  late final discover = Discover(connection: seerr, requests: requests, now: _services.now, logger: _services.logger);

  /// What the server says without being asked. Open while the app is in view.
  late final events = ServerEvents(client: client, connector: _services.socketConnector, logger: _services.logger);

  late final languages = Languages(client);

  late final connection = Connection(
    client: client,
    device: _services.preferences,
    logger: _services.logger,
    network: _services.platform.network,
    now: _services.clock.steadyNow,
  );

  late final details = DetailsLoader(
    client: client,
    library: library,
    collections: collections,
    logger: _services.logger,
    findVersion: (item) => player.playback.findVersion(item),
  );
  late final people = People(client: client);
  late final lineups = Lineups(client: client, library: library);
  late final playlists = Playlists(client: client, library: library, userId: account.userId);
  late final collections = Collections(client: client, library: library);
  late final editor = ItemEditor(client: client, library: library);
  late final batches = BatchEditor(
    client: client,
    library: library,
    editor: editor,
    playlists: playlists,
    collections: collections,
  );

  /// The rows of the home screen. Kept here so that they are still there when someone comes back to them.
  late final home = Home(
    client: client,
    library: library,
    profile: profile,
    preferences: preferences,
    logger: _services.logger,
    liveTv: liveTv,
    kept: KeptViews(store: _services.platform.store, accountId: account.id, isKnown: _isKnown),
  );

  final keptLists = KeptLists();
  late final arrangement = LibraryArrangement(client: client, profile: profile);

  Search newSearch([BaseItemDto? library]) => Search(
    client: client,
    logger: _services.logger,
    now: _services.now,
    library: library,
    here: library?.id == hereLibraryId ? here : null,
    beyond: (term, above) => requests.newSearchShelf(term, above: above, library: library),
  );

  /// Everything this app plays goes through this one player.
  late final QueuePlayer player = _newPlayer();

  /// Whether something is on that the keys for playing are for, here or on the device chosen.
  bool get isAnythingOn => !player.isIdle || devices.playing != null;

  /// Where others ask for something to be played, whether or not anybody sees the app.
  late final entrance = Entrance(player: player, music: music, library: library);

  /// What they listened to last here. Only followed where someone may go on with it without a page.
  late final memory = MediaMemory(
    store: _services.platform.store,
    accountId: account.id,
    isKnown: _isKnown,
    isUnnoted: () => player.isUnnoted.value,
    now: _services.now,
  );

  /// Their music and audiobooks, for whatever draws them itself.
  late final tree = MediaTree(
    client: client,
    library: library,
    music: musicLibrary,
    videos: MediaVideos(client: client, library: library, liveTv: liveTv, findHome: () => home),
    memory: memory,
    say: nameMediaWord,
    logger: _services.logger,
    now: _services.now,
    onDevice: here,
  );

  /// Plays on where they stopped, as whoever presses play means it who sees no page. Returns false when there is nothing,
  /// or throws a [MediaException] that says why. A video that is still open waits for somebody who looks.
  Future<bool> goOn() async {
    if (player.isIdle || player.hasVideo) {
      return await entrance.play(() => tree.play(MediaTree.goOn));
    }

    await entrance.press(const ControlPress(ControlButton.play));
    return true;
  }

  Car? get _car => _services.platform.car;

  /// Whether what is only heard has a picture that somebody may ask for.
  bool get canAskForPicture =>
      player.canWatch || _car?.state.value == CarState.still && (player.state.value.item?.isSoundAlone ?? false);

  /// Goes on with that picture, and so does all that follows.
  void askForPicture() {
    _car?.ask();
    player.watch();
  }

  /// What was left halfway when the device ended the app. Null where it does not say that it did.
  late final Comeback? comeback = _services.platform.isComingBack == null
      ? null
      : Comeback(store: _services.platform.store, accountId: account.id, player: player, logger: _services.logger);

  /// A picture in the size that is shown outside of this app.
  Future<Uint8List> loadControlsPicture(Artwork artwork) =>
      _services.pictures.load(artwork.uri(client, width: controlsPictureWidth), serverId: account.serverId);

  /// What plays, shown and controlled outside of this app. Null where the device has nothing for it.
  late final ControlsLink? controls = switch (_services.platform.mediaControls) {
    final MediaControls controls => ControlsLink(
      controls: controls,
      player: player,
      entrance: entrance,
      devices: devices,
      profile: profile,
      findSpeeds: () => _services.platform.capabilities.speeds,
      loadPicture: loadControlsPicture,
      now: _services.clock.steadyNow,
      logger: _services.logger,
    ),
    null => null,
  };

  late final subtitles = SubtitleSearch(
    client: client,
    library: library,
    player: player,
    logger: _services.logger,
    onAdded: () => changes.add(const LibraryChange.anything()),
  );

  /// Whether this person may have it that nothing they watch is noted. Whoever set an age limit may want to look.
  bool get canGoUnnoted => profile.hasAgeLimit == false;

  /// Songs and videos behind the pages of titles, which make way for [player].
  late final theme = ThemePlayer(
    client: client,
    player: _services.platform.player,
    turns: _services.playerTurns,
    findCapabilities: () => _services.platform.capabilities,
    person: preferences,
    queue: player,
    logger: _services.logger,
  );

  late final photos = Photos(
    client: client,
    library: library,
    // A hand gets at the last ones by themselves, as in every other app with photos on the same device.
    preferences: PhotoPreferences(
      settings,
      account.id,
      initialOrder: _services.platform.atHand.value.touch ? PhotoOrder.newest : PhotoOrder.name,
    ),
  );

  late final books = Books(
    client: client,
    library: library,
    files: files,
    logger: _services.logger,
    isPlayerBusy: () => !player.isIdle,
    isUnnoted: () => player.isUnnoted.value,
    now: _services.now,
    preferences: BookPreferences(settings, account.id),
  );

  /// What others do here from their phones.
  late final commands = RemoteCommands(
    client: client,
    events: events,
    player: player,
    entrance: entrance,
    library: library,
    profile: profile,
    logger: _services.logger,
  );

  /// Watching together with others.
  late final syncPlay = SyncPlay(
    client: client,
    events: events,
    player: player,
    library: library,
    profile: profile,
    settings: GroupSettings(_services.platform.store),
    steady: () => _services.clock.steady,
    logger: _services.logger,
  );

  /// Playing on Chromecasts from here. Null where nobody does.
  late final Casts? casts = switch (_services.castReach) {
    null => null,
    (:final ways, :final open) => Casts(
      isOn: _services.preferences.usesCasts,
      client: client,
      account: account,
      signIn: CastSignIn(
        client: client,
        account: account,
        store: _services.platform.store,
        logger: _services.logger,
        onToken: _services._tokens.add,
      ),
      address: CastAddress(
        ways: ways,
        check: (address, {required id}) {
          _services._hosts.add(address.host);
          return _services.connector.check(address, id: id);
        },
      ),
      store: _services.platform.store,
      open: (device) {
        _services._hosts.add(device.address);
        return open(device);
      },
      findBitrate: () async => switch (await connection.getLimit()) {
        (:final chosen, :final measured, automatic: _) => chosen ?? measured,
      },
      findPage: () => profile.user.value?.configuration?.castReceiverId,
      check: (proof) => checkProof(proof, now: _services.now()),
      steady: () => _services.clock.steady,
      logger: _services.logger,
    ),
  };

  /// Playing on other devices from here.
  late final devices = RemoteDevices(
    client: client,
    events: events,
    player: player,
    library: library,
    music: musicLibrary,
    syncPlay: syncPlay,
    userId: account.userId,
    steady: () => _services.clock.steady,
    logger: _services.logger,
    casts: casts,
  );

  late final notices = ServerNotices(
    events: events,
    profile: profile,
    onDeleted: () => unawaited(_services.checkSignIn(account.token!)),
  );

  /// What playing changed, for the library to hear of once no video hides the pages.
  final changes = StreamController<LibraryChange>.broadcast();

  /// Parts of the first screen that someone asked for from elsewhere, see [goTo].
  final places = StreamController<Place>.broadcast();

  /// Goes to a part of the first screen, wherever in [navigator] someone is.
  void goTo(Place place, NavigatorState navigator) {
    navigator.popUntil((route) => route.isFirst);
    places.add(place);
  }

  late final liveTv = LiveTv(
    client: client,
    userId: account.userId,
    profile: profile,
    events: events,
    logger: _services.logger,
    now: _services.now,
  );

  late final guide = _newGuide();
  late final watch = LiveWatch(guide: guide, player: player, now: liveTv.now);
  late final dial = ChannelDial(liveTv: liveTv, logger: _services.logger);

  late final musicLibrary = Music(
    client: client,
    library: library,
    logger: _services.logger,
    store: _services.platform.store,
    accountId: account.id,
  );
  late final music = MusicPlayer(
    player: player,
    music: musicLibrary,
    library: library,
    events: events.all,
    logger: _services.logger,
  );

  /// Loads the profile, again if the server could not be reached at first, and keeps the name and
  /// picture shown for this person up to date. Their settings may have changed on another TV meanwhile.
  Future<void> loadProfile() async {
    profile.user.listen((user) {
      final known = _services.accounts.find(account.id);
      if (user != null && known != null && (known.userName != user.name || known.imageTag != user.primaryImageTag)) {
        unawaited(
          _services.accounts.update(
            account,
            (known) => known.copyWith(userName: user.name, imageTag: () => user.primaryImageTag),
          ),
        );
      }
      if (!canGoUnnoted) {
        player.isUnnoted.value = false;
      }
    });
    events.isConnected.listen((isConnected) {
      if (isConnected && profile.user.value == null) {
        unawaited(profile.reload());
      }
      if (isConnected) {
        unawaited(settings.sync());
      }
    });
    seerr.start();
    await Future.wait([profile.load(), settings.sync()]);
  }

  /// Favourite channels can come first, so another favourite moves them. So does having watched one, which only
  /// gets here after the video, because the channel keys need the list to stay as it is.
  Guide _newGuide() {
    final guide = Guide(
      liveTv: liveTv,
      logger: _services.logger,
      // Such a device ends the app out of sight without a word, and whoever comes back knows of no new start.
      filter: _services.platform.use == DeviceUse.carried ? preferences.channelFilter : null,
    );
    library.revision.listen((_) => guide.channels.value.refresh());
    return guide;
  }

  QueuePlayer _newPlayer() {
    final queue = PlayQueue();
    return QueuePlayer(
      queue: queue,
      library: library,
      extras: VideoExtras(client: client, logger: _services.logger),
      profile: profile,
      connection: connection,
      device: _services.preferences,
      person: preferences,
      logger: _services.logger,
      now: _services.clock.steadyNow,
      playback: Playback(
        client: client,
        player: _services.platform.player,
        planner: PlaybackPlanner(
          client: client,
          findCapabilities: () => _services.platform.capabilities,
          device: _services.preferences,
          findPolicy: () => profile.policy,
          here: here,
          now: _services.clock.steadyNow,
        ),
        reporter: PlaybackReporter(
          client: client,
          logger: _services.logger,
          queue: queue,
          // Songs change nothing worth loading every list again for, and there are many of them.
          onStopped: (change) => music.song.value?.isSong ?? false ? null : changes.add(change),
        ),
        files: files,
        logger: _services.logger,
        turns: _services.playerTurns,
        streams: _services.openStreams,
        relay: _services.platform.relay,
        ranges: _services.shownRanges,
        refused: _services.refusedFiles,
        shifts: _services.subtitleShifts,
        subtitleLook: preferences.subtitleLook,
        isScreenFollowing: _services.preferences.isScreenFollowing,
        now: _services.clock.steadyNow,
      ),
    );
  }
}

class ServicesScope extends InheritedWidget {
  const ServicesScope({super.key, required this.services, required super.child});

  final Services services;

  static Services of(BuildContext context) => maybeOf(context)!;

  /// Null before the app has found out what it runs on.
  static Services? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<ServicesScope>()?.services;

  @override
  bool updateShouldNotify(ServicesScope old) => false;
}

class SessionScope extends InheritedWidget {
  const SessionScope({super.key, required this.session, required super.child});

  final Session session;

  static Session of(BuildContext context) => maybeOf(context)!;

  /// Null before someone has signed in.
  static Session? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<SessionScope>()?.session;

  @override
  bool updateShouldNotify(SessionScope old) => false;
}
