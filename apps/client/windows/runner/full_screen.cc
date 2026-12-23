#include "full_screen.h"

#include <flutter/standard_method_codec.h>

FullScreen::FullScreen(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), channel_(messenger, "client/full_screen", &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    Set(std::get<bool>(*call.arguments()));
    result->Success();
  });
}

WINDOWPLACEMENT FullScreen::PlaceWithout() const {
  WINDOWPLACEMENT place = before_;
  if (!is_on_) {
    GetWindowPlacement(window_, &place);
  }
  return place;
}

void FullScreen::Set(bool is_on) {
  if (is_on == is_on_) {
    return;
  }

  before_ = PlaceWithout();
  is_on_ = is_on;
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  if (is_on) {
    SetWindowLongPtr(window_, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
    Follow();
  } else {
    SetWindowLongPtr(window_, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    SetWindowPlacement(window_, &before_);
  }
  // The frame around it is only drawn anew when it is asked for.
  SetWindowPos(window_, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  channel_.InvokeMethod("isOn", std::make_unique<flutter::EncodableValue>(is_on));
}

void FullScreen::Follow() {
  if (!is_on_ || IsIconic(window_)) {
    return;
  }

  MONITORINFO screen = {sizeof(screen)};
  GetMonitorInfo(MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST), &screen);
  RECT now;
  GetWindowRect(window_, &now);
  if (!EqualRect(&now, &screen.rcMonitor)) {
    const RECT& area = screen.rcMonitor;
    SetWindowPos(window_, HWND_TOP, area.left, area.top, area.right - area.left, area.bottom - area.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  }
}
