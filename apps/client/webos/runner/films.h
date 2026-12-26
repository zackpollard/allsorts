#pragma once

#include <cstdint>

// Films on an LG TV, for `player_library.dart`. The TV has a library that plays them. All of it is asked on a thread of
// its own, one question after the other: some take long, and nothing on the screen may wait for that.

#define EVERYFIN_ASKED_BY_NAME __attribute__((visibility("default"), used))

extern "C" {

/// Hears the answer to the question with that `number`, and what it took in microseconds. The number is 0 for what the
/// library says by itself about a film, as JSON. After a refusal, `text` says why, and `value` is one of `Refusal`. The
/// `text` is a copy that whoever hears it has to free. Nothing is told after `EndFilms`.
using FilmsTell = void (*)(int32_t place, int32_t number, int64_t value, int64_t took, char* text);

EVERYFIN_ASKED_BY_NAME void everyfin_films_listen(FilmsTell tell);

/// The library has five places for films, from 0 on. What `call` stands for is in films.cc, in the order of `FilmCall`
/// in Dart.
EVERYFIN_ASKED_BY_NAME void everyfin_films_ask(int32_t number, int32_t call, int32_t place, const char* text,
                                               const char* options, int64_t value);
}

/// Before the window goes away: a TV may freeze when a film outlives the window that shows it.
void EndFilms();
