#include "next_copy.h"

#include <cstdlib>
#include <string>

namespace {

constexpr wchar_t kMark[] = L"--again";
constexpr wchar_t kFrontMark[] = L"--again-in-front";

bool has_mark(const wchar_t* mark) { return __argc > 1 && wcscmp(__wargv[1], mark) == 0; }

}  // namespace

void start_next_copy(HWND window) {
  const bool is_in_front = GetForegroundWindow() == window;
  wchar_t* program = nullptr;
  _get_wpgmptr(&program);
  std::wstring line = L"\"" + std::wstring(program) + L"\" " + (is_in_front ? kFrontMark : kMark);
  STARTUPINFO wish = {sizeof(wish)};
  wish.dwFlags = STARTF_USESHOWWINDOW;
  wish.wShowWindow = IsIconic(window) ? SW_SHOWMINNOACTIVE : SW_SHOWNORMAL;
  PROCESS_INFORMATION made;
  if (CreateProcess(program, line.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &wish, &made) && is_in_front) {
    AllowSetForegroundWindow(made.dwProcessId);
  }
}

bool is_next_copy() { return has_mark(kMark) || goes_to_front(); }

bool goes_to_front() { return has_mark(kFrontMark); }
