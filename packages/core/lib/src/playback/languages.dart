import 'package:jellyfin_api/jellyfin_api.dart';

/// The languages the server knows, asked for once.
class Languages {
  Languages(this._client);

  final JellyfinClient _client;
  Future<List<CultureDto>>? _all;

  /// By name, after the [likely] ones, because there are hundreds. Asks again after a failure.
  Future<List<CultureDto>> getAll({Set<String?> likely = const {}}) async {
    final all = await (_all ??= _load().onError<Exception>((error, stack) {
      _all = null;
      Error.throwWithStackTrace(error, stack);
    }));
    // Many have no short code, which is written as nothing at all.
    bool isLikely(CultureDto language) => [
      language.threeLetterISOLanguageName,
      language.twoLetterISOLanguageName,
    ].any((code) => code != null && code.isNotEmpty && likely.contains(code));

    return [...all.where(isLikely), ...all.where((language) => !isLikely(language))];
  }

  Future<List<CultureDto>> _load() async {
    final cultures = await _client.localization.getCultures();
    return [...cultures.where((culture) => culture.threeLetterISOLanguageName?.isNotEmpty ?? false)]
      ..sort((a, b) => (a.displayName ?? '').compareTo(b.displayName ?? ''));
  }
}
