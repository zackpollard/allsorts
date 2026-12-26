// Stands in for the media library of an LG TV. It plays by the clock and shows nothing, but it fetches what it is given
// and says what LG's open plugins, browser and media pipeline show that a TV says, in the same order. How a real one
// behaves has to be seen on a TV.
//
// Rules make it slow, silent or wrong, as in "unload.after=3000 seek.after=never play.takes=1000". They come from
// `stand_in_rule`, or from the file that STAND_IN names, which is read again for every film.
//
// What is in the film: duration, width, height, pictures, sounds. The duration of one in pieces is in its list.
//
// What each of load, unload, play, pause, seek, speed and sound does:
// - .takes: how many milliseconds
// - .result: what it answers, 0 for a yes
// - .after: after how many milliseconds the TV says that it is done, or never. So does "end" for the end of a film.
// - .twice: 1 to have that said twice
// - .error: the number of the error that comes instead
//
// After a jump it stands still for as many milliseconds as "buffering" says. Its library goes on naming the old place until it
// has said a time from the new one, as a TV with webOS 11.2.0 did.
//
// With unload.waits=1, closing waits until whoever the film comes from has answered.
#include "NDL/NDL_media.h"

#include <netdb.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

namespace {

using Clock = std::chrono::steady_clock;
constexpr int kPlaces = 5;
constexpr int kNever = -1;
constexpr double kAhead = 20000;
constexpr size_t kEnough = 1 << 20;

int64_t MillisecondsSince(Clock::time_point start) {
  return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
}

void Sleep(int milliseconds) { std::this_thread::sleep_for(std::chrono::milliseconds(milliseconds)); }

// Around everything here.
std::recursive_mutex mutex;
using Lock = std::lock_guard<std::recursive_mutex>;
std::map<std::string, std::string> rules;
std::string said;
std::atomic<int> callers{0};
std::atomic<int> most_callers{0};
int chosen = 0;
void (*listeners[kPlaces])(char*) = {};

void Rule(const std::string& text) {
  std::istringstream words(text);
  for (std::string word; words >> word;) {
    const size_t middle = word.find('=');
    if (middle != std::string::npos) {
      rules[word.substr(0, middle)] = word.substr(middle + 1);
    }
  }
}

int Find(const std::string& name, int otherwise) {
  Lock lock(mutex);
  const auto rule = rules.find(name);
  return rule == rules.end() ? otherwise : rule->second == "never" ? kNever : atoi(rule->second.c_str());
}

void Note(const std::string& call) {
  Lock lock(mutex);
  said += std::to_string(chosen) + " " + call + "\n";
}

struct Film {
  int place;
  std::string address;
  double duration = 0;
  /// What has come of one in pieces, and whether that is all.
  double come = 0;
  bool is_whole = true;
  double position = 0;
  double speed = 1;
  bool is_playing = false;
  bool has_ended = false;
  /// How many jumps have yet to fetch what comes after them.
  int jumps = 0;
  /// What the library names in place of where it is, or nothing of the kind.
  double old_place = 0;
  Clock::time_point since = Clock::now();
  std::atomic<bool> is_over{false};
  std::atomic<int> connection{-1};
  std::thread fetching;

  /// Where it is now, and where it stays until it is told something else.
  double Now() {
    if (is_playing && jumps == 0) {
      position += MillisecondsSince(since) * speed;
    }
    since = Clock::now();
    const double end = is_whole ? duration : come;
    return position = end > 0 ? std::min(position, end) : position;
  }

  double Name() { return old_place == kNever ? Now() : old_place; }
};
std::shared_ptr<Film> films[kPlaces];

void Say(int place, const std::string& event) {
  void (*hear)(char*);
  {
    Lock lock(mutex);
    hear = listeners[place];
  }
  if (hear) {
    // The library has it back as soon as whoever hears is done.
    std::vector<char> text(event.begin(), event.end());
    text.push_back(0);
    hear(text.data());
    std::fill(text.begin(), text.end() - 1, '?');
  }
}

void SayError(int place, int code) {
  Say(place, "{\"error\":{\"errorCode\":" + std::to_string(code) + ",\"errorText\":\"stand-in\",\"mediaId\":\"m\"}}");
}

void SayTime(int place, double time) {
  Say(place, "{\"currentTime\":{\"currentTime\":" + std::to_string(static_cast<int64_t>(time)) + ",\"mediaId\":\"m\"}}");
}

/// What a TV says about a call, once it is through with it.
void Later(const std::string& call, int place, int milliseconds, std::function<void()> say) {
  const int error = Find(call + ".error", 0);
  const int after = Find(call + ".after", milliseconds);
  const int times = Find(call + ".twice", 0) ? 2 : 1;
  if (after == kNever) {
    return;
  }
  std::thread([=] {
    Sleep(after);
    for (int time = 0; time < times; time++) {
      error ? SayError(place, error) : say();
    }
  }).detach();
}

/// Reads all there is at an address, or nothing. A film that is over ends that, if it may.
bool Fetch(Film& film, const std::string& address, std::string* text) {
  const size_t host_at = address.find("://") + 3;
  const size_t path_at = std::min(address.find('/', host_at), address.size());
  std::string host = address.substr(host_at, path_at - host_at);
  const size_t port_at = host.rfind(':');
  const std::string port = port_at == std::string::npos ? "80" : host.substr(port_at + 1);
  const std::string name = host.substr(0, port_at);
  addrinfo wanted = {}, *found = nullptr;
  wanted.ai_socktype = SOCK_STREAM;
  if (getaddrinfo(name.c_str(), port.c_str(), &wanted, &found) != 0) {
    return false;
  }

  const int connection = socket(found->ai_family, SOCK_STREAM, 0);
  const bool is_connected = connect(connection, found->ai_addr, found->ai_addrlen) == 0;
  freeaddrinfo(found);
  film.connection = connection;
  const std::string question = "GET " + (path_at < address.size() ? address.substr(path_at) : "/") +
                               " HTTP/1.0\r\nHost: " + host + "\r\nUser-Agent: Everyfin\r\nConnection: close\r\n\r\n";
  std::string answer;
  if (is_connected && !film.is_over && send(connection, question.data(), question.size(), MSG_NOSIGNAL) > 0) {
    char room[65536];
    // Of a whole film only the beginning is of use here.
    for (ssize_t more; (text || answer.size() < kEnough) && (more = recv(connection, room, sizeof room, 0)) > 0;) {
      answer.append(room, more);
    }
  }
  film.connection = -1;
  close(connection);
  const bool is_there = answer.compare(0, 5, "HTTP/") == 0 && answer.find(" 200 ") < 20;
  if (is_there && text) {
    *text = answer.substr(answer.find("\r\n\r\n") + 4);
  }
  return is_there;
}

double AddUp(const std::string& list) {
  double total = 0;
  for (size_t at = 0; (at = list.find("#EXTINF:", at)) != std::string::npos;) {
    total += atof(list.c_str() + (at += 8)) * 1000;
  }
  return total;
}

/// Reads the list and the pieces in it for as long as it plays. Those before the place it is at are left out.
void FetchPieces(const std::shared_ptr<Film>& film, std::function<void(int)> begin) {
  size_t done = 0;
  while (!film->is_over) {
    std::string list;
    if (!Fetch(*film, film->address, &list)) {
      return begin(400);
    }

    {
      Lock lock(mutex);
      film->is_whole = list.find("#EXT-X-ENDLIST") != std::string::npos;
      film->duration = film->is_whole ? AddUp(list) : 0;
    }

    std::istringstream lines(list);
    size_t count = 0;
    double total = 0;
    for (std::string line; std::getline(lines, line);) {
      if (line.compare(0, 8, "#EXTINF:") == 0) {
        total += atof(line.c_str() + 8) * 1000;
      }
      if (line.empty() || line[0] == '#' || ++count <= done) {
        continue;
      }

      const std::string folder = film->address.substr(0, film->address.find('?'));
      const std::string piece = line.find("://") != std::string::npos ? line
                                : line[0] == '/' ? film->address.substr(0, film->address.find('/', 8)) + line
                                                 : folder.substr(0, folder.rfind('/') + 1) + line;
      bool is_past = false;
      while (!film->is_over) {
        Lock lock(mutex);
        if (film->come - film->Now() < kAhead) {
          is_past = total < film->position;
          break;
        }
        mutex.unlock();
        Sleep(100);
        mutex.lock();
      }
      if (film->is_over) {
        return;
      }
      if (!is_past && !Fetch(*film, piece, nullptr)) {
        return SayError(film->place, 300);
      }

      done = count;
      Lock lock(mutex);
      film->come = total;
      begin(0);
    }
    if (film->is_whole) {
      return;
    }

    for (int tenth = 0; tenth < 10 && !film->is_over; tenth++) {
      Sleep(100);
    }
  }
}

void Tick(const std::shared_ptr<Film>& film) {
  while (!film->is_over) {
    Sleep(200);
    double now;
    bool has_ended = false;
    double ahead;
    {
      Lock lock(mutex);
      if (!film->is_playing || film->is_over || film->jumps > 0) {
        continue;
      }
      now = film->Now();
      film->old_place = kNever;
      ahead = film->is_whole ? -1 : film->come - now;
      has_ended = film->is_whole && film->duration > 0 && now >= film->duration;
      film->is_playing = !has_ended;
    }
    SayTime(film->place, now);
    Say(film->place, "{\"bufferRange\":{\"beginTime\":" + std::to_string(static_cast<int64_t>(now)) +
                         ",\"endTime\":" + std::to_string(static_cast<int64_t>(now + std::max(ahead, 0.0)) / 1000) +
                         ",\"remainingTime\":" + std::to_string(static_cast<int64_t>(ahead)) + ",\"percent\":100}}");
    if (has_ended) {
      Later("end", film->place, 0, [=] { Say(film->place, "{\"endOfStream\":{\"mediaId\":\"m\"}}"); });
    }
  }
}

void Describe(const Film& film) {
  const int sounds = Find("sounds", 2);
  const int pictures = Find("pictures", 1);
  std::string tracks;
  for (int sound = 0; sound < sounds; sound++) {
    tracks += std::string(sound ? "," : "") + "{\"trackId\":" + std::to_string(sound) +
              ",\"codec\":\"AAC\",\"language\":\"en\",\"channels\":2}";
  }
  const auto say = [&](const std::string& program) {
    Say(film.place, "{\"sourceInfo\":{\"container\":\"m\",\"numPrograms\":1,\"seekable\":true,\"programInfo\":[{" +
                        program + "}]}}");
  };
  // First all of it is 0.
  say("\"duration\":0,\"numAudioTracks\":0,\"numVideoTracks\":0");
  say("\"duration\":" + std::to_string(static_cast<int64_t>(film.duration)) + ",\"numAudioTracks\":" +
      std::to_string(sounds) + ",\"audioTrackInfo\":[" + tracks + "],\"numVideoTracks\":" + std::to_string(pictures));
  if (pictures > 0) {
    Say(film.place, "{\"videoInfo\":{\"width\":" + std::to_string(Find("width", 1920)) + ",\"height\":" +
                        std::to_string(Find("height", 1080)) + ",\"frameRate\":24,\"hdrType\":\"none\"}}");
  }
}

/// A call of the library: how long it takes, and what it answers. Two at once is one too many.
int Call(const std::string& name, const std::string& about, std::function<void()> act = nullptr) {
  most_callers = std::max<int>(most_callers, ++callers);
  Note(name + about);
  Sleep(Find(name + ".takes", 0));
  const int result = Find(name + ".result", 0);
  if (result == 0 && act) {
    act();
  }
  callers--;
  return result;
}

std::shared_ptr<Film> Current() {
  Lock lock(mutex);
  return films[chosen];
}

}  // namespace

extern "C" {
__attribute__((visibility("default"))) void stand_in_rule(const char* text) {
  Lock lock(mutex);
  rules.clear();
  Rule(text);
}
/// All that was asked so far, a line for each call after the number of its place, and how many calls there were at a
/// time.
__attribute__((visibility("default"))) const char* stand_in_said() {
  static std::string copy;
  Lock lock(mutex);
  copy = said + "at once " + std::to_string(most_callers) + "\n";
  said.clear();
  return copy.c_str();
}
}

int NDL_MediaSetPlayer(int place) {
  Lock lock(mutex);
  chosen = place;
  return 0;
}
int NDL_MediaInit(int) { return Call("begin", ""); }
int NDL_MediaInitWithWindowId(int, const char* window) { return Call("begin", std::string(" ") + window); }
int NDL_MediaSubscribeEvents(void (*hear)(char*)) {
  Lock lock(mutex);
  listeners[chosen] = hear;
  return 0;
}
const char* NDL_MediaGetError() { return "stand-in says no"; }

int NDL_MediaLoadWithOption(const char* address, const char* options) {
  if (const char* file = getenv("STAND_IN")) {
    std::ifstream text(file);
    Lock lock(mutex);
    rules.clear();
    Rule({std::istreambuf_iterator<char>(text), {}});
  }
  return Call("load", std::string(" ") + address + " " + options, [&] {
    auto film = std::make_shared<Film>();
    film->place = chosen;
    film->address = address;
    film->duration = Find("duration", 7200000);
    const std::string choices = options;
    const size_t start = choices.find("\"start\":");
    film->position = start == std::string::npos ? 0 : atof(choices.c_str() + start + 8);
    const auto begin = [film, has_begun = std::make_shared<bool>(false)](int error) {
      if (*has_begun || film->is_over) {
        return;
      }
      *has_begun = true;
      if (error) {
        return SayError(film->place, error);
      }
      Later("load", film->place, 20, [film] {
        if (!film->is_over) {
          Describe(*film);
          if (film->position > 0) {
            SayTime(film->place, film->position);
          }
          Say(film->place, "{\"loadCompleted\":{\"mediaId\":\"m\"}}");
        }
      });
    };
    film->fetching = std::thread([film, begin] {
      if (film->address.find("m3u8") != std::string::npos) {
        film->is_whole = false;
        return FetchPieces(film, begin);
      }
      if (film->address.compare(0, 4, "http") != 0) {
        return begin(0);
      }
      begin(Fetch(*film, film->address, nullptr) ? 0 : 202);
    });
    std::thread(Tick, film).detach();
    Lock lock(mutex);
    films[chosen] = film;
  });
}

int NDL_MediaUnload() {
  const auto film = Current();
  if (!film) {
    return Call("unload", " nothing") - 1;
  }

  return Call("unload", "", [&] {
    film->is_over = true;
    if (!Find("unload.waits", 0) && film->connection >= 0) {
      shutdown(film->connection, SHUT_RDWR);
    }
    film->fetching.join();
    const int place = film->place;
    Later("unload", place, 30, [place] { Say(place, "{\"unloadCompleted\":{\"mediaId\":\"m\"}}"); });
    Lock lock(mutex);
    films[place] = nullptr;
  });
}

int NDL_MediaPlay() {
  const auto film = Current();
  return film
             ? Call("play", "",
                    [&] {
                      Lock lock(mutex);
                      film->Now();
                      film->is_playing = true;
                      Later("play", film->place, 10, [film] { Say(film->place, "{\"playing\":{\"mediaId\":\"m\"}}"); });
                    })
             : -1;
}

int NDL_MediaPause() {
  const auto film = Current();
  return film
             ? Call("pause", "",
                    [&] {
                      Lock lock(mutex);
                      film->Now();
                      film->is_playing = false;
                      Later("pause", film->place, 10, [film] { Say(film->place, "{\"paused\":{\"mediaId\":\"m\"}}"); });
                    })
             : -1;
}

int NDL_MediaSeekTo(long long milliseconds) {
  const auto film = Current();
  return film ? Call("seek", " " + std::to_string(milliseconds),
                     [&] {
                       Later("seek", film->place, 50, [=] {
                         {
                           Lock lock(mutex);
                           film->old_place = film->Name();
                           film->jumps++;
                           film->position = milliseconds;
                         }
                         Say(film->place, "{\"seekDone\":{\"mediaId\":\"m\"}}");
                         Say(film->place, "{\"bufferingStart\":{\"mediaId\":\"m\"}}");
                         Sleep(Find("buffering", 100));
                         {
                           Lock lock(mutex);
                           film->Now();
                           film->jumps--;
                         }
                         if (film->is_over) {
                           return;
                         }
                         Say(film->place, "{\"bufferingEnd\":{\"mediaId\":\"m\"}}");
                       });
                     })
              : -1;
}

int NDL_MediaSetPlaybackRate(double speed) {
  const auto film = Current();
  return film ? Call("speed", " " + std::to_string(speed).substr(0, 4),
                     [&] {
                       Lock lock(mutex);
                       film->Now();
                       film->speed = speed;
                       if (Find("speed.error", 0)) {
                         Later("speed", film->place, 10, [] {});
                       }
                     })
              : -1;
}

int NDL_MediaSelectTrack(const char* kind, int number) {
  return Current() ? Call("sound", std::string(" ") + kind + " " + std::to_string(number)) : -1;
}

long long NDL_MediaGetCurrentPosition() {
  const auto film = Current();
  Sleep(Find("position.takes", 0));
  Lock lock(mutex);
  return film ? static_cast<long long>(film->Name()) : -1;
}
