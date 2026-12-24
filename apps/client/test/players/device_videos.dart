import 'dart:io';

/// The videos of `tool/make_test_videos.sh`, for tests that run on a device. They are made on the PC, which has the
/// encoders for it, and handed out at the address `TEST_VIDEOS`.
Future<Directory> fetchVideos() async {
  final from = Uri.parse(const String.fromEnvironment('TEST_VIDEOS'));
  final folder = await Directory.systemTemp.createTemp('videos');
  final http = HttpClient();
  final list = await (await http.getUrl(from.resolve('list.txt'))).close();
  final names = await list.transform(systemEncoding.decoder).join();
  for (final name in names.split('\n').where((name) => name.isNotEmpty)) {
    final video = await (await http.getUrl(from.resolve(name))).close();
    await video.pipe(File('${folder.path}/$name').openWrite());
  }
  return folder;
}
