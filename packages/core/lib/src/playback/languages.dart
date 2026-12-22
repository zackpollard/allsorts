import 'package:jellyfin_api/jellyfin_api.dart';

/// The languages the server knows, asked for once.
class Languages {
  Languages(this._client);

  final JellyfinClient _client;
  Future<List<CultureDto>>? _all;

  /// By name. One that failed to load is asked for again.
  Future<List<CultureDto>> getAll() => _all ??= _load().onError<Exception>((error, stack) {
    _all = null;
    Error.throwWithStackTrace(error, stack);
  });

  Future<List<CultureDto>> _load() async {
    final cultures = await _client.localization.getCultures();
    return [...cultures.where((culture) => culture.threeLetterISOLanguageName?.isNotEmpty ?? false)]
      ..sort((a, b) => (a.displayName ?? '').compareTo(b.displayName ?? ''));
  }
}
