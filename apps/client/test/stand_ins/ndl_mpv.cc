// Stands in for the media library of an LG TV, as ndl_media.cc does, but with a real player behind it: mpv, from the
// library that MPV_LIBRARY names. So the promises that the app counts on (players/player_promises.dart) can be tried
// with real films, broken connections and lists that grow. What a TV makes of those has to be seen on a TV.
#include <dlfcn.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "NDL/NDL_media.h"

namespace {

constexpr int kPlaces = 5;
constexpr double kWait = 0.1;
constexpr int64_t kMissingAtEnd = 1000;

// Of mpv/client.h, which not every computer with the library has.
enum { kEndFile = 7, kPlaybackRestart = 21 };
enum { kEndReached = 0, kEndedByError = 4 };
enum { kNothingToPlay = -16, kUnknownFormat = -17 };
struct Event {
  int id;
  int error;
  uint64_t reply;
  void* data;
};
struct EndFile {
  int reason;
  int error;
};

void* const library = dlopen(getenv("MPV_LIBRARY"), RTLD_NOW);
template <typename Function>
Function* Find(const char* name) {
  return reinterpret_cast<Function*>(dlsym(library, name));
}
const auto create = Find<void*()>("mpv_create");
const auto initialize = Find<int(void*)>("mpv_initialize");
const auto set_option = Find<int(void*, const char*, const char*)>("mpv_set_option_string");
const auto set_property = Find<int(void*, const char*, const char*)>("mpv_set_property_string");
const auto get_property = Find<char*(void*, const char*)>("mpv_get_property_string");
const auto run = Find<int(void*, const char**)>("mpv_command");
const auto wait_event = Find<Event*(void*, double)>("mpv_wait_event");
const auto destroy = Find<void(void*)>("mpv_terminate_destroy");
const auto release = Find<void(void*)>("mpv_free");

struct Film {
  int place;
  void* player = nullptr;
  bool is_loaded = false;
  int64_t length = 0;
  int64_t received = 0;
  std::atomic<bool> is_jumping{false};
  std::atomic<bool> is_over{false};
  std::thread following;

  std::string Read(const char* name) {
    char* found = get_property(player, name);
    const std::string text = found ? found : "";
    release(found);
    return text;
  }
  int64_t ReadTime(const char* name) { return static_cast<int64_t>(atof(Read(name).c_str()) * 1000); }
};

std::mutex mutex;
int chosen = 0;
void (*listeners[kPlaces])(char*) = {};
std::shared_ptr<Film> films[kPlaces];

std::shared_ptr<Film> Current() {
  std::lock_guard<std::mutex> lock(mutex);
  return films[chosen];
}

void Say(int place, const std::string& name, const std::string& about = "") {
  const std::string event = "{\"" + name + "\":{" + about + (about.empty() ? "" : ",") + "\"mediaId\":\"m\"}}";
  std::vector<char> text(event.begin(), event.end());
  text.push_back(0);
  listeners[place](text.data());
}

void SayError(int place, int code) {
  Say(place, "error", "\"errorCode\":" + std::to_string(code) + ",\"errorText\":\"stand-in\"");
}

void Describe(Film& film) {
  const int count = atoi(film.Read("track-list/count").c_str());
  int sounds = 0;
  for (int track = 0; track < count; track++) {
    sounds += film.Read(("track-list/" + std::to_string(track) + "/type").c_str()) == "audio";
  }
  const bool has_picture = !film.Read("video-params/w").empty();
  Say(film.place, "sourceInfo",
      "\"programInfo\":[{\"duration\":" + std::to_string(film.length) +
          ",\"numAudioTracks\":" + std::to_string(sounds) + ",\"numVideoTracks\":" + (has_picture ? "1" : "0") + "}]");
  if (has_picture) {
    Say(film.place, "videoInfo",
        "\"width\":" + film.Read("video-params/w") + ",\"height\":" + film.Read("video-params/h"));
  }
}

void OnEnd(Film& film, const EndFile& end) {
  if (end.reason == kEndedByError) {
    SayError(film.place, end.error == kUnknownFormat ? 204 : end.error == kNothingToPlay ? 200 : 202);
  } else if (end.reason == kEndReached) {
    if (film.is_jumping.exchange(false)) {
      Say(film.place, "seekDone");
    }
    // mpv takes what came before the connection broke off for all there is.
    film.received < film.length - kMissingAtEnd ? SayError(film.place, 300) : Say(film.place, "endOfStream");
  }
}

void OnEvent(Film& film, const Event& event) {
  if (event.id == kEndFile) {
    OnEnd(film, *static_cast<EndFile*>(event.data));
  } else if (event.id == kPlaybackRestart && !film.is_loaded) {
    film.is_loaded = true;
    Describe(film);
    Say(film.place, "loadCompleted");
  } else if (event.id == kPlaybackRestart && film.is_jumping.exchange(false)) {
    Say(film.place, "seekDone");
  }
}

void Follow(const std::shared_ptr<Film>& film) {
  while (!film->is_over) {
    film->length = std::max(film->length, film->ReadTime("duration"));
    film->received = std::max({film->received, film->ReadTime("demuxer-cache-time"), film->ReadTime("time-pos")});
    OnEvent(*film, *wait_event(film->player, kWait));
    if (film->is_loaded && !film->is_over) {
      Say(film->place, "currentTime", "\"currentTime\":" + std::to_string(film->ReadTime("time-pos")));
      Say(film->place, "bufferRange",
          "\"remainingTime\":" + std::to_string(film->ReadTime("demuxer-cache-duration")) + ",\"percent\":100");
    }
  }
  destroy(film->player);
  Say(film->place, "unloadCompleted");
}

int Set(const char* name, const std::string& value) {
  const auto film = Current();
  return film ? set_property(film->player, name, value.c_str()) : -1;
}

}  // namespace

int NDL_MediaSetPlayer(int place) {
  std::lock_guard<std::mutex> lock(mutex);
  chosen = place;
  return 0;
}
int NDL_MediaInit(int) { return 0; }
int NDL_MediaInitWithWindowId(int, const char*) { return 0; }
int NDL_MediaSubscribeEvents(void (*hear)(char*)) {
  listeners[chosen] = hear;
  return 0;
}
const char* NDL_MediaGetError() { return "stand-in says no"; }

int NDL_MediaLoadWithOption(const char* address, const char* options) {
  auto film = std::make_shared<Film>();
  film->place = chosen;
  film->player = create();
  const char* const start = strstr(options, "\"start\":");
  const std::string from = start ? "+" + std::to_string(atof(start + strlen("\"start\":")) / 1000) : "none";
  // Nobody hears a voice that gets higher with the speed, and a pretended processor is too slow to keep it as it is.
  const std::vector<std::pair<const char*, const char*>> choices = {{"config", "no"},
                                                                    {"vo", "null"},
                                                                    {"ao", "null"},
                                                                    {"idle", "yes"},
                                                                    {"pause", "yes"},
                                                                    {"hr-seek", "yes"},
                                                                    {"tls-verify", "yes"},
                                                                    {"cache", "yes"},
                                                                    {"ytdl", "no"},
                                                                    {"start", from.c_str()},
                                                                    {"load-scripts", "no"},
                                                                    {"audio-display", "no"},
                                                                    {"audio-pitch-correction", "no"}};
  for (const auto& [name, value] : choices) {
    set_option(film->player, name, value);
  }
  if (strstr(address, ".m3u8")) {
    set_option(film->player, "demuxer-lavf-o", "live_start_index=0");
  }
  if (initialize(film->player) < 0) {
    return -1;
  }

  const char* load[] = {"loadfile", address, nullptr};
  run(film->player, load);
  film->following = std::thread(Follow, film);
  std::lock_guard<std::mutex> lock(mutex);
  films[chosen] = film;
  return 0;
}

int NDL_MediaUnload() {
  const auto film = Current();
  if (!film) {
    return -1;
  }

  film->is_over = true;
  film->following.detach();
  std::lock_guard<std::mutex> lock(mutex);
  films[chosen] = nullptr;
  return 0;
}

int NDL_MediaPlay() { return Set("pause", "no"); }
int NDL_MediaPause() { return Set("pause", "yes"); }
int NDL_MediaSetPlaybackRate(double speed) { return Set("speed", std::to_string(speed)); }
int NDL_MediaSelectTrack(const char*, int number) { return Set("aid", std::to_string(number + 1)); }

int NDL_MediaSeekTo(long long milliseconds) {
  const auto film = Current();
  if (!film) {
    return -1;
  }

  // Of a list that still grows, only what is in it can be gone to.
  if (milliseconds > film->ReadTime("duration") && film->Read("path").find(".m3u8") != std::string::npos) {
    SayError(film->place, 700);
    return 0;
  }

  film->is_jumping = true;
  const std::string place = std::to_string(milliseconds / 1000.0);
  const char* jump[] = {"seek", place.c_str(), "absolute+exact", nullptr};
  return run(film->player, jump);
}

long long NDL_MediaGetCurrentPosition() {
  const auto film = Current();
  return film ? film->ReadTime("time-pos") : -1;
}
