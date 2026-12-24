#include <shobjidl_core.h>
#include <windows.h>

#include "window.h"

namespace {

// Longer than a copy that is just closing may take.
constexpr DWORD kPatience = 10'000;
constexpr DWORD kStep = 50;
constexpr UINT kAnswerLimit = 1'000;

// Has the copy that runs come to the front. Returns false when there is none yet, or it is about to go.
bool bring_other_forward() {
  HWND other = FindWindow(APPLICATION_ID, nullptr);
  if (other == nullptr) {
    return false;
  }

  // Only what someone just started may put a window in front of theirs, and may pass that on.
  DWORD process = 0;
  GetWindowThreadProcessId(other, &process);
  AllowSetForegroundWindow(process);
  DWORD_PTR is_shown = FALSE;
  SendMessageTimeout(other, Window::ShowMessage(), 0, 0, SMTO_ABORTIFHUNG, kAnswerLimit, &is_shown);
  return is_shown;
}

// Whoever has this is the only copy of the app that this person runs. The system takes it back however that one ends.
bool become_only_copy() {
  HANDLE turn = CreateMutex(nullptr, FALSE, APPLICATION_ID);
  for (DWORD waited = 0; waited < kPatience; waited += kStep) {
    if (WaitForSingleObject(turn, waited == 0 ? 0 : kStep) != WAIT_TIMEOUT) {
      return true;
    }

    if (bring_other_forward()) {
      return false;
    }
  }
  return false;
}

}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int show) {
  // Libraries come from the folder of the app or from Windows, and never from wherever someone started it.
  SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!become_only_copy()) {
    return EXIT_SUCCESS;
  }

  // The taskbar puts the window with the shortcut that has the same ID.
  SetCurrentProcessExplicitAppUserModelID(APPLICATION_ID);
  // A browser is opened through this.
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE))) {
    return EXIT_FAILURE;
  }

  {
    Window window(show);
    MSG message;
    while (GetMessage(&message, nullptr, 0, 0) > 0) {
      TranslateMessage(&message);
      DispatchMessage(&message);
    }
  }
  CoUninitialize();
  return EXIT_SUCCESS;
}
