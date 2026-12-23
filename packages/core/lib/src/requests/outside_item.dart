import 'package:jellyfin_api/jellyfin_api.dart';

/// What the service for requests can name. Everything there goes by the number TMDB gave it.
enum OutsideKind { film, series, person, filmGenre, seriesGenre, studio, network }

typedef OutsideRef = ({OutsideKind kind, int number});

/// The id of an item that did not come from the server.
String outsideId(OutsideKind kind, int number) => 'tmdb-${kind.name}-$number';

/// Null for the id of anything on the server.
OutsideRef? readOutsideId(String? id) {
  final parts = id?.split('-') ?? const [];
  if (parts.length != 3 || parts.first != 'tmdb') {
    return null;
  }

  final (kind, number) = (OutsideKind.values.asNameMap()[parts[1]], int.tryParse(parts[2]));
  return kind == null || number == null ? null : (kind: kind, number: number);
}

/// A film or series of which only the number is known.
BaseItemDto newNameless(OutsideRef title) => BaseItemDto.of(
  id: outsideId(title.kind, title.number),
  type: title.kind == OutsideKind.film ? BaseItemKind.movie : BaseItemKind.series,
);

/// A title that is not from our library is an ordinary item with an id of its own form, so that every card, grid,
/// heading and page can show it.
extension OutsideItem on BaseItemDto {
  OutsideRef? get outside => readOutsideId(id);

  bool get isOutside => outside != null;

  /// The number by which a title of the library is known outside. Needs [ItemFields.providerIds].
  int? get tmdbNumber => int.tryParse('${providerIds?['Tmdb']}');
}
