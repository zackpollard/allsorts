#include "screen_keeper.h"

ScreenKeeper::ScreenKeeper() {
  static wchar_t why[] = L"A video is playing";
  REASON_CONTEXT reason = {POWER_REQUEST_CONTEXT_VERSION, POWER_REQUEST_CONTEXT_SIMPLE_STRING};
  reason.Reason.SimpleReasonString = why;
  request_ = PowerCreateRequest(&reason);
}

ScreenKeeper::~ScreenKeeper() {
  if (request_ != INVALID_HANDLE_VALUE) {
    CloseHandle(request_);
  }
}

bool ScreenKeeper::Keep(bool is_on) {
  if (is_on == is_on_) {
    return true;
  }

  // Each of these is counted.
  const BOOL is_done = is_on ? PowerSetRequest(request_, PowerRequestDisplayRequired)
                             : PowerClearRequest(request_, PowerRequestDisplayRequired);
  if (is_done) {
    is_on_ = is_on;
  }
  return is_done;
}
