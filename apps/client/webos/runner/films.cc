// The places, a function for each of them, and that nothing here ever tells the library to quit are after
// webos_player.cc in LG's video_player (https://github.com/lg-flutter-webos/plugins at 1ed3e58): Copyright 2023 LG
// Electronics Inc., BSD-3-Clause, see apps/client/assets/licences/flutter_webos.txt.
#include "films.h"

#include <NDL/NDL_media.h>
#include <dlfcn.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <iterator>
#include <mutex>
#include <string>
#include <thread>
#include <utility>

namespace {

constexpr int kPlaces = 5;
constexpr char kLibrary[] = "libNDL_media.so.1";
/// Longer than this, nobody waits for an app to go away.
constexpr auto kEndLimit = std::chrono::seconds(3);

enum class Call : int32_t { kTake, kLoad, kPlay, kPause, kSeek, kSpeed, kSound, kPosition, kUnload };
enum Refusal : int64_t { kRefused = -1, kMissing = -2 };
/// The answer to an unload where there was no film.
constexpr int64_t kNothingThere = 1;

/// What the library has in a place. A film is only gone once the library says so: after a no it may still be there.
enum class Film { kNone, kThere, kLeaving };

/// Found while the app runs, so that it also opens on a TV without this library.
#define EACH_FUNCTION(use)                                                                                      \
  use(SetPlayer) use(InitWithWindowId) use(Init) use(SubscribeEvents) use(LoadWithOption) use(Unload) use(Play) \
      use(Pause) use(SeekTo) use(SetPlaybackRate) use(SelectTrack) use(GetCurrentPosition) use(GetError)

struct Library {
#define HOLD(name) decltype(&NDL_Media##name) name = nullptr;
  EACH_FUNCTION(HOLD)
#undef HOLD

  bool is_open = false;

  /// Says what is missing.
  std::string Open() {
    if (is_open) {
      return "";
    }

    void* file = dlopen(kLibrary, RTLD_NOW);
    if (!file) {
      return dlerror();
    }

#define FIND(name)                                                                              \
  if (!(name = reinterpret_cast<decltype(&NDL_Media##name)>(dlsym(file, "NDL_Media" #name)))) { \
    return std::string(kLibrary) + " has no NDL_Media" #name;                                   \
  }
    EACH_FUNCTION(FIND)
#undef FIND
    is_open = true;
    return "";
  }
};

struct Question {
  int32_t number;
  Call call;
  int32_t place;
  std::string text;
  std::string options;
  int64_t value;
};

struct Answer {
  int64_t value = 0;
  std::string error;
};

struct Films {
  // Around all but what only the thread that asks uses.
  std::mutex mutex;
  std::condition_variable changed;
  std::deque<Question> questions;
  FilmsTell tell = nullptr;
  bool is_served = false;
  Film places[kPlaces] = {};

  Library library;
  bool has_begun[kPlaces] = {};
  bool is_heard[kPlaces] = {};
};

/// Its thread goes on until the program is gone, and so does this.
Films& films = *new Films;

void Tell(int32_t place, int32_t number, int64_t value, int64_t took, const char* text) {
  std::lock_guard<std::mutex> lock(films.mutex);
  if (films.tell) {
    films.tell(place, number, value, took, text ? strdup(text) : nullptr);
  }
}

void SetPlace(int place, Film film) {
  std::lock_guard<std::mutex> lock(films.mutex);
  films.places[place] = film;
  films.changed.notify_all();
}

/// The library does not say which film an event is about, so each place has a function of its own. It is called on a
/// thread of the library, maybe in the middle of a call.
template <int place>
void OnEvent(char* event) {
  if (!event) {
    return;
  }

  if (strstr(event, "\"unloadCompleted\"")) {
    SetPlace(place, Film::kNone);
  }
  Tell(place, 0, 0, 0, event);
}
constexpr void (*kListeners[kPlaces])(char*) = {OnEvent<0>, OnEvent<1>, OnEvent<2>, OnEvent<3>, OnEvent<4>};

/// A place gets its window once and for all, with the first film.
int Begin(const Question& question) {
  const Library& tv = films.library;
  const int place = question.place;
  if (!films.has_begun[place]) {
    const int result = question.text.empty() ? tv.Init(0) : tv.InitWithWindowId(0, question.text.c_str());
    if (result != 0) {
      return result;
    }
    films.has_begun[place] = true;
  }
  if (!films.is_heard[place]) {
    const int result = tv.SubscribeEvents(kListeners[place]);
    if (result != 0) {
      return result;
    }
    films.is_heard[place] = true;
  }
  return 0;
}

int Do(const Question& question) {
  const Library& tv = films.library;
  switch (question.call) {
    case Call::kTake:
      return Begin(question);
    case Call::kLoad:
      return tv.LoadWithOption(question.text.c_str(), question.options.c_str());
    case Call::kPlay:
      return tv.Play();
    case Call::kPause:
      return tv.Pause();
    case Call::kSeek:
      return tv.SeekTo(question.value);
    case Call::kSpeed:
      // In thousandths.
      return tv.SetPlaybackRate(question.value / 1000.0);
    case Call::kSound:
      return tv.SelectTrack("audio", static_cast<int>(question.value));
    case Call::kUnload:
      return tv.Unload();
    case Call::kPosition:
      break;
  }
  return -1;
}

Answer Ask(const Question& question) {
  Library& tv = films.library;
  if (std::string missing = tv.Open(); !missing.empty()) {
    return {kMissing, std::move(missing)};
  }

  // Which place is meant is one setting for the whole library.
  int64_t result = tv.SetPlayer(question.place);
  if (result == 0) {
    result = question.call == Call::kPosition ? tv.GetCurrentPosition() : Do(question);
  }
  const bool is_place = question.call == Call::kPosition && result >= 0;
  if (result == 0 || is_place) {
    return {result, ""};
  }

  const char* error = tv.GetError();
  return {kRefused, error && *error ? error : "Result " + std::to_string(result)};
}

/// The next question, once there is one. From here on its film counts as being there, or as leaving.
Question Take() {
  std::unique_lock<std::mutex> lock(films.mutex);
  films.changed.wait(lock, [] { return !films.questions.empty(); });
  Question question = std::move(films.questions.front());
  films.questions.pop_front();
  Film& film = films.places[question.place];
  if (question.call == Call::kLoad) {
    film = Film::kThere;
  } else if (question.call == Call::kUnload && film == Film::kThere) {
    film = Film::kLeaving;
  }
  return question;
}

/// What a no leaves behind. The film may be gone all the same, as events come at any time.
void OnRefusal(const Question& question) {
  if (question.call == Call::kLoad) {
    SetPlace(question.place, Film::kNone);
  } else if (question.call == Call::kUnload) {
    std::lock_guard<std::mutex> lock(films.mutex);
    Film& film = films.places[question.place];
    film = film == Film::kLeaving ? Film::kThere : film;
  }
}

bool IsEmpty(int place) {
  std::lock_guard<std::mutex> lock(films.mutex);
  return films.places[place] == Film::kNone;
}

void Serve() {
  while (true) {
    const Question question = Take();
    if (question.call == Call::kUnload && IsEmpty(question.place)) {
      Tell(question.place, question.number, kNothingThere, 0, nullptr);
      continue;
    }

    const auto start = std::chrono::steady_clock::now();
    const Answer answer = Ask(question);
    const auto took = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - start);
    if (!answer.error.empty()) {
      OnRefusal(question);
    }
    Tell(question.place, question.number, answer.value, took.count(),
         answer.error.empty() ? nullptr : answer.error.c_str());
  }
}

}  // namespace

void everyfin_films_listen(FilmsTell tell) {
  std::lock_guard<std::mutex> lock(films.mutex);
  films.tell = tell;
}

void everyfin_films_ask(int32_t number, int32_t call, int32_t place, const char* text, const char* options,
                        int64_t value) {
  std::lock_guard<std::mutex> lock(films.mutex);
  films.questions.push_back({number, static_cast<Call>(call), place, text, options, value});
  if (!films.is_served) {
    films.is_served = true;
    std::thread(Serve).detach();
  }
  films.changed.notify_all();
}

void EndFilms() {
  std::unique_lock<std::mutex> lock(films.mutex);
  films.tell = nullptr;
  films.questions.clear();
  for (int place = 0; place < kPlaces; place++) {
    // One that leaves already is waited for. Asked twice, the library might say that there is nothing before it is gone.
    if (films.places[place] == Film::kThere) {
      films.questions.push_back({0, Call::kUnload, place, "", "", 0});
    }
  }
  films.changed.notify_all();
  films.changed.wait_for(lock, kEndLimit, [] {
    return std::all_of(std::begin(films.places), std::end(films.places),
                       [](Film film) { return film == Film::kNone; });
  });
}
