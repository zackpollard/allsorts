import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'constants.dart';
import 'observable.dart';
import 'playback/stream_facts.dart';
import 'time_zones.dart';

/// Small settings that survive a restart. Reads are immediate, from memory.
abstract interface class KeyValueStore {
  String? read(String key);

  Future<void> write(String key, String? value);

  /// Forgets every key that starts with [prefix].
  Future<void> removeAll(String prefix);

  /// Completes when all that was written so far survives a restart, or could not be kept.
  Future<void> flush();
}

/// The clocks of a device.
abstract interface class DeviceClock {
  /// The time of day, as far as the device knows it. It may be set at any moment.
  DateTime now();

  /// How long the device has been on, asleep or not.
  Duration get uptime;

  /// Whether it knows how far it is from UTC.
  bool get hasTimeZone;

  /// Whether an app can have a time zone of its own.
  bool get canSetTimeZone;

  /// Has all local times follow [rule], one of [timeZones], or the device again.
  void setTimeZone(String? rule);
}

abstract interface class Logger {
  void debug(String message);

  void error(String message, [Object? error, StackTrace? stack]);
}

class DiscoveredServer {
  const DiscoveredServer({required this.id, required this.name, required this.address});

  final String id;
  final String name;

  /// As the server's owner wrote it, so possibly without `https://`.
  final String address;
}

/// Finds servers on the local network.
abstract interface class ServerDiscovery {
  /// Ends with [SearchRefused] where the device does not let this app do so.
  Stream<DiscoveredServer> search();
}

/// Whoever owns the device has said no when it asked whether this app may look around at home. It cannot reach a server
/// there by its address either.
class SearchRefused implements Exception {
  const SearchRefused({required this.openSettings});

  /// Shows where to change that.
  final Future<void> Function() openSettings;
}

enum NetworkKind {
  none,

  /// As much as one likes, as at home.
  free,

  /// Every byte costs something, or is taken off what someone has paid for, as on a mobile network.
  costly,
}

/// How a device gets out to servers. The [id] only tells ways of one kind apart, such as the Wi-Fi at home and another.
typedef NetworkWay = ({NetworkKind kind, String id});

/// The networks of a device that is carried around.
abstract interface class Network {
  /// Known from the start, before anybody asks a server. Changes with every other way out, also with one that costs as
  /// much, and while the app is out of sight for as long as anything of it runs.
  Observable<NetworkWay> get way;
}

/// Something at home that plays what it is told with Google Cast: a Chromecast, a TV, a speaker or a group of speakers. It
/// says all of this about itself, and nobody has checked it.
typedef CastNeighbour = ({
  /// Its own, which stays when it gets another name or address. Two may well have the same name.
  String id,

  /// What people call it. Never empty.
  String name,

  /// Such as "Chromecast Ultra". Empty when it does not say.
  String model,

  /// In numbers. One that only counts in a single network names that too, as in `fe80::1%eth0`.
  String address,

  /// A group of speakers is at the address of one of them, with a port of its own.
  int port,

  /// Otherwise there is only sound.
  bool hasPicture,
});

/// Looks for Chromecasts and speakers in the networks that this device is in.
abstract interface class CastSearch {
  /// All that are there, once more with each change. It looks for as long as somebody listens, and not a moment longer.
  /// Everybody keeps the place where they were found, and newcomers go to the end.
  ///
  /// The first list comes when the search has begun, and is often empty. So there is none while the owner of the device is
  /// asked whether this app may look around at home. When they say no, or take back their yes later on, a [SearchRefused]
  /// comes instead. That does not end it: once they allow it after all, there are lists again.
  Stream<List<CastNeighbour>> search();
}

/// What the system of a device knows about the ways to others.
abstract interface class Ways {
  /// The numbers that [name] stands for here, the best first. None when nobody knows it.
  Future<List<String>> lookUp(String name);

  /// Which of its own addresses this device speaks from [towards] another one, which is given in numbers. The other one
  /// can answer there. Null when no way leads to it, or the system does not say.
  String? findOwn({required String towards});
}

/// The other apps of a device.
abstract interface class OtherApps {
  /// Shows a page of the internet in one of them, which takes the place of this app until someone leaves it. Returns
  /// whether there was one that opened.
  Future<bool> open(Uri page);
}

class FilePart {
  const FilePart({required this.bytes, required this.start, required this.total});

  final Uint8List bytes;

  /// Where in the file [bytes] begin.
  final int start;

  /// Length of the whole file.
  final int total;
}

/// Reads files from the server in parts.
abstract interface class FileReader {
  /// Whether [uri] leads to something that is on this device, so that nobody has to look for the server first.
  bool isHere(Uri uri);

  /// The bytes from [start] up to [end], or the whole file when the server does not do parts.
  /// Throws [ServerUnreachable], [RequestRejected], or [FileTooLarge] for a whole file beyond [wholeLimit].
  Future<FilePart> read(
    Uri uri, {
    required String authorization,
    required int start,
    required int end,
    int wholeLimit = wholeFileLimit,
  });
}

/// The server only offers a file whole, and it is more than a TV can hold.
class FileTooLarge implements Exception {
  const FileTooLarge();
}

/// Where the app keeps what someone takes along, out of sight of other apps. Names have no folders in them.
///
/// Anything but [read] and [write] works on files of any size, so none of it may hold a whole file.
abstract interface class DownloadFolder {
  /// Everything in it, by name, with how many bytes each has. Files come and go meanwhile, which is no reason to fail.
  Future<Map<String, int>> list();

  /// What was not there at the last [list], because it is on a card that is not in the device. It comes back with that.
  Set<String> get away;

  /// How many bytes one file has, or null when there is none.
  Future<int?> getSize(String name);

  /// How many bytes there is still room for where the file [of] is, or where files are put when there is none of that name.
  /// Throws [PlaceGone].
  Future<int> getRoom({String? of});

  /// The bytes from [start] up to [end], or up to the end of the file when that comes first.
  Future<Uint8List> read(String name, int start, int end);

  /// Puts a small file there, or in the place of another. Whatever happens meanwhile, one of the two is there whole.
  /// Throws [NoRoomLeft].
  Future<void> write(String name, Uint8List bytes);

  /// Puts [bytes] at the end of a file, which is made when there is none. Throws [NoRoomLeft], [PlaceGone] and
  /// [TooLargeForPlace].
  Future<void> append(String name, Uint8List bytes);

  /// Takes a file along to where files are put by now, which somebody may have changed since it was begun. Returns false when
  /// that is where it is. Throws what [append] does.
  Future<bool> move(String name);

  /// Takes away what a file has beyond [size].
  Future<void> cut(String name, int size);

  /// Replaces what has the new name.
  Future<void> rename(String name, String to);

  /// Nothing happens when there is no such file. One that is [away] is not waited for any longer.
  Future<void> delete(String name);

  /// For players and whatever else opens files by itself.
  Uri locate(String name);
}

class NoRoomLeft implements Exception {
  const NoRoomLeft();
}

/// Files are to go to a card that is not in the device.
class PlaceGone implements Exception {
  const PlaceGone();
}

/// Many a small card takes no file of 4 GB or more.
class TooLargeForPlace implements Exception {
  const TooLargeForPlace();
}

/// What is fetched at the same time: one large file, or a few small ones.
enum FetchLane {
  videos(atOnce: 1),
  songs(atOnce: 3),

  /// Pictures, subtitles and whatever else belongs to a title.
  extras(atOnce: 3);

  const FetchLane({required this.atOnce});

  final int atOnce;
}

/// A file on the server, and how many bytes that has.
typedef FileOriginal = ({Uri uri, int size});

/// One file to fetch.
class FetchOrder {
  const FetchOrder({
    required this.name,
    required this.uri,
    required this.authorization,
    required this.lane,
    this.size,
    this.mayCost = false,
    this.isPaused = false,
    this.isInPieces = false,
    this.about,
    this.original,
  });

  /// What it is called in the [DownloadFolder] once all of it is there, and not before.
  final String name;
  final Uri uri;

  /// The header that goes with the question.
  final String authorization;
  final FetchLane lane;

  /// How many bytes the server says it has. A file of another size is another file.
  final int? size;

  /// Whether it may be fetched where every byte costs something, as on a mobile network.
  final bool mayCost;

  /// Whether somebody has it wait. What there is of it stays.
  final bool isPaused;

  /// Whether [uri] leads to a stream that the server makes of a video, as a player would get it. What comes of that is
  /// put together to one file. See [PieceList] and [PieceFile].
  final bool isInPieces;

  /// How many bytes that will have, as far as anybody can tell before.
  final int? about;

  /// What the stream is made of. With another size its pieces are no longer those of the same video. Null when the server
  /// does not know how large it is.
  final FileOriginal? original;

  /// Whether a part of it is good for something after a break.
  bool get canGoOn => size != null || isInPieces;

  (String, Uri, String, FetchLane, int?, bool, bool, bool, int?, FileOriginal?) get _facts =>
      (name, uri, authorization, lane, size, mayCost, isPaused, isInPieces, about, original);

  @override
  bool operator ==(Object other) => other is FetchOrder && other._facts == _facts;

  @override
  int get hashCode => _facts.hashCode;
}

enum FetchPhase { waiting, running, done, failed }

/// Why a file is not on its way. All up to [serverAway] may pass, and then it goes on by itself.
enum FetchProblem {
  noNetwork,

  /// Only one where every byte costs something.
  costlyNetwork,

  /// Not without going below [roomToKeep].
  noRoom,

  /// See [PlaceGone].
  placeGone,
  serverAway,

  /// See [TooLargeForPlace].
  tooLarge,

  /// The server does not let this person have it, or does not know them any more.
  notAllowed,

  /// The server no longer has it.
  gone,

  /// The server has another file in its place by now.
  changed;

  bool get mayPass => index <= serverAway.index;
}

/// How it stands with one file.
class FetchReport {
  const FetchReport({required this.name, required this.phase, this.received = 0, this.total, this.problem, this.made});

  final String name;
  final FetchPhase phase;
  final int received;

  /// Null as long as nobody has said it.
  final int? total;

  /// Null while it runs, once it is there, and while it only waits for its turn.
  final FetchProblem? problem;

  /// What really comes of an order in pieces, by the first of them. With a bitrate once all of it is there.
  final StreamFacts? made;

  (String, FetchPhase, int, int?, FetchProblem?, StreamFacts?) get _facts =>
      (name, phase, received, total, problem, made);

  @override
  bool operator ==(Object other) => other is FetchReport && other._facts == _facts;

  @override
  int get hashCode => _facts.hashCode;

  @override
  String toString() => '$name: ${phase.name} $received/$total ${problem?.name}';
}

/// Fetches files in the background, on phones also while the app is out of sight or has been ended.
///
/// It goes on by itself after whatever may pass, from where it was, with pauses that grow as in [fetchPause]. It never
/// puts anything under the name of an order before that is whole, and leaves [roomToKeep] free.
abstract interface class Fetcher {
  /// How it stands with a file, whenever that changes. A few times a second at most for each.
  Stream<FetchReport> get reports;

  /// What has become of everything that was ordered last, also by an app that was ended meanwhile.
  Future<List<FetchReport>> recall();

  /// All that is to be fetched, in this order as far as [FetchLane.atOnce] lets it. What is under way and not in here any
  /// more is stopped and thrown away, and nothing is reported of it once this has returned. What is in here as before just
  /// goes on, and one that has failed stays so.
  Future<void> want(List<FetchOrder> orders);

  /// Tries everything at once, whether it waits or has failed. With [names] only those of them.
  Future<void> retry({Set<String>? names});
}

/// A file, or a part of one, that a system is to load by itself.
class SystemLoad {
  const SystemLoad({
    required this.id,
    required this.uri,
    required this.authorization,
    required this.lane,
    required this.mayCost,
    this.part,
  });

  /// Can be the name of a file.
  final String id;
  final Uri uri;
  final String authorization;
  final FetchLane lane;
  final bool mayCost;

  /// From the first byte up to the one after the last. Null for all there is.
  final ({int start, int end})? part;

  /// Everything about it that is another once the server has moved or somebody has signed in anew.
  String get facts => '$mayCost $authorization $uri';
}

enum LoadPhase {
  /// Under way, or waiting for a network. A system does not say which.
  running,

  /// The server has said all it had to say. That may have been no.
  over,

  /// The system has given up.
  lost,
}

/// How it stands with a [SystemLoad].
class LoadReport {
  const LoadReport({
    required this.id,
    this.phase = LoadPhase.running,
    this.facts,
    this.received = 0,
    this.statusCode,
    this.total,
  });

  final String id;
  final LoadPhase phase;

  /// The [SystemLoad.facts] it was begun with. Only what is recalled has them, while it is under way.
  final String? facts;

  /// Without what a server sends along with a refusal.
  final int received;

  /// What the server answered. Null until it does.
  final int? statusCode;

  /// Length of the whole file, where the server says it.
  final int? total;

  bool get isUnderWay => phase == LoadPhase.running;

  bool get isWhole => phase == LoadPhase.over && (statusCode == 200 || statusCode == 206);
}

/// Has a system load files, which goes on with it while the app sleeps and after it was ended. What has come stays until
/// it is dropped.
abstract interface class SystemLoader {
  /// How it stands with one, whenever that changes. A few times a second at most for each.
  Stream<LoadReport> get reports;

  /// Everything that was begun and not dropped, also by an app that was ended meanwhile.
  Future<List<LoadReport>> recall();

  /// Another one with the same ID has to be dropped first.
  Future<void> begin(SystemLoad load);

  /// Stops it, and throws away what there is of it.
  Future<void> drop(String id);

  /// What has come of one that is over, from [start] on. Throws [ServerUnreachable] when that is gone.
  Stream<List<int>> read(String id, {required int start});
}

/// The beginning of what a server answers when it is asked for a file.
class FileAnswer {
  const FileAnswer({required this.statusCode, this.start = 0, this.total, this.bytes = const Stream.empty()});

  final int statusCode;

  /// Where in the file [bytes] begin.
  final int start;

  /// Length of the whole file. Null when the server does not say.
  final int? total;

  /// Nothing for any status but 200 and 206. Ends in [ServerUnreachable] when the line breaks.
  final Stream<List<int>> bytes;
}

/// Fetches files of any length from the server.
abstract interface class FileSource {
  /// What there is from [start] on. Throws [ServerUnreachable].
  Future<FileAnswer> open(Uri uri, {required String authorization, required int start});

  /// Tells the server something, and does not care what it says. Throws [ServerUnreachable].
  Future<void> tell(String method, Uri uri, {required String authorization});
}

typedef ClientFactory = JellyfinClient Function(ServerRoute route, {String? token});
