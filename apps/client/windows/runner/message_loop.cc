#include "message_loop.h"

void run_until(const bool& is_done, DWORD limit) {
  const ULONGLONG start = GetTickCount64();
  for (ULONGLONG waited = 0; !is_done && waited < limit; waited = GetTickCount64() - start) {
    MsgWaitForMultipleObjects(0, nullptr, FALSE, static_cast<DWORD>(limit - waited), QS_ALLINPUT);
    MSG message;
    while (!is_done && PeekMessage(&message, nullptr, 0, 0, PM_REMOVE)) {
      // The end of the app is for the loop around this one.
      if (message.message == WM_QUIT) {
        return PostQuitMessage(static_cast<int>(message.wParam));
      }

      TranslateMessage(&message);
      DispatchMessage(&message);
    }
  }
}
