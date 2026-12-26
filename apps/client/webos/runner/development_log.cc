#include "development_log.h"

#include <PmLogLib.h>
#include <execinfo.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <syslog.h>
#include <unistd.h>

#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <string>

namespace {

constexpr char kRealApp[] = "org.everyfin";
constexpr int kMostCalls = 64;

// LG's engine and the program around it speak to the log of the TV, and nobody can read that on a TV from a shop. The library for it
// can pass everything on to the system's log, and that can say it a second time. A TV with webOS 11.2.0 did not, so what the app
// prints takes a way of its own (development_log.dart).
void RepeatSystemLog() {
  // It opens the log the first time somebody asks for this, so ours has to come after.
  PmLogContext context;
  PmLogGetContext("flutter", &context);
  openlog(nullptr, LOG_PERROR, LOG_USER);
}

void WriteDownEnd(int signal) {
  void* calls[kMostCalls];
  const int count = backtrace(calls, kMostCalls);
  dprintf(STDERR_FILENO, "The program was ended by signal %d\n", signal);
  backtrace_symbols_fd(calls, count, STDERR_FILENO);
  std::signal(signal, SIG_DFL);
  raise(signal);
}

}  // namespace

void StartDevelopmentLog() {
  char program[PATH_MAX];
  const ssize_t length = readlink("/proc/self/exe", program, sizeof(program));
  if (length <= 0 || length == sizeof(program)) {
    return;
  }

  // An app is installed in a folder with its ID for a name.
  std::string folder(program, length);
  folder.erase(folder.rfind('/'));
  const std::string id = folder.substr(folder.rfind('/') + 1);
  if (id == kRealApp) {
    return;
  }

  for (const char* part : {"/appdata", "/log"}) {
    folder += part;
    mkdir(folder.c_str(), S_IRWXU | S_IRGRP | S_IXGRP | S_IROTH | S_IXOTH);
  }
  const std::string log = folder + "/" + id;
  rename(log.c_str(), (log + ".before").c_str());
  const int file = open(log.c_str(), O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH);
  if (file < 0) {
    return;
  }

  dup2(file, STDOUT_FILENO);
  dup2(file, STDERR_FILENO);
  close(file);
  RepeatSystemLog();
  dprintf(STDERR_FILENO, "The program starts\n");
  std::atexit([] { dprintf(STDERR_FILENO, "The program ends by itself\n"); });
  for (const int signal : {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGSYS, SIGTERM}) {
    std::signal(signal, WriteDownEnd);
  }
}
