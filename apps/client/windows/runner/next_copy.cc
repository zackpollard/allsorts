#include "next_copy.h"

#include <cstdlib>
#include <string>

namespace {

constexpr wchar_t kMark[] = L"--again";
constexpr wchar_t kFrontMark[] = L"--again-in-front";

// A driver that is installed can go more than once, so a film gets two more tries.
constexpr int kMostTries = 2;
constexpr ULONGLONG kLasting = 60'000;

const ULONGLONG start = GetTickCount64();

bool has_mark(const wchar_t* mark) { return __argc > 1 && wcscmp(__wargv[1], mark) == 0; }

// How many copies in a row before this one did not last.
int count_tries() { return __argc > 2 ? _wtoi(__wargv[2]) : 0; }

}  // namespace

void start_next_copy(HWND window) {
  const bool is_in_front = GetForegroundWindow() == window;
  wchar_t* program = nullptr;
  _get_wpgmptr(&program);
  const int tries = GetTickCount64() - start < kLasting ? count_tries() + 1 : 0;
  std::wstring line = L"\"" + std::wstring(program) + L"\" " + (is_in_front ? kFrontMark : kMark) + L" " +
                      std::to_wstring(tries);
  STARTUPINFO wish = {sizeof(wish)};
  wish.dwFlags = STARTF_USESHOWWINDOW;
  wish.wShowWindow = IsIconic(window) ? SW_SHOWMINNOACTIVE : SW_SHOWNORMAL;
  PROCESS_INFORMATION made;
  if (CreateProcess(program, line.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &wish, &made) && is_in_front) {
    AllowSetForegroundWindow(made.dwProcessId);
  }
}

bool is_next_copy() { return has_mark(kMark) || goes_to_front(); }

bool brings_back() { return is_next_copy() && count_tries() <= kMostTries; }

bool goes_to_front() { return has_mark(kFrontMark); }
