#include "full_screen.h"

#include <flutter/standard_method_codec.h>

namespace {

void cover_screen(HWND window) {
  MONITORINFO screen = {sizeof(screen)};
  GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &screen);
  RECT now;
  GetWindowRect(window, &now);
  if (!EqualRect(&now, &screen.rcMonitor)) {
    const RECT& area = screen.rcMonitor;
    SetWindowPos(window, HWND_TOP, area.left, area.top, area.right - area.left, area.bottom - area.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  }
}

}  // namespace

FullScreen::FullScreen(flutter::BinaryMessenger* messenger, HWND window, const WindowPlace& place)
    : window_(window),
      channel_(messenger, "client/full_screen", &flutter::StandardMethodCodec::GetInstance()),
      is_on_(place.is_full_screen),
      is_wanted_(place.is_full_screen),
      before_(place) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    Set(std::get<bool>(*call.arguments()));
    result->Success();
  });
  if (is_on_) {
    channel_.InvokeMethod("isOn", std::make_unique<flutter::EncodableValue>(true));
  }
}

void FullScreen::Begin(HWND window) {
  SetWindowLongPtr(window, GWL_STYLE, GetWindowLongPtr(window, GWL_STYLE) & ~WS_OVERLAPPEDWINDOW);
  cover_screen(window);
}

void FullScreen::SavePlace() const {
  WindowPlace place = PlaceWithout();
  place.is_full_screen = is_wanted_;
  place.Save();
}

WindowPlace FullScreen::PlaceWithout() const { return is_on_ ? before_ : WindowPlace::Of(window_); }

void FullScreen::Set(bool is_on) {
  is_wanted_ = is_on;
  // A window that is closed is hidden first. The video that ends then must not bring it back.
  if (is_on == is_on_ || !IsWindowVisible(window_)) {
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
    before_.Give(window_);
  }
  // The frame around it is only drawn anew when it is asked for.
  SetWindowPos(window_, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  channel_.InvokeMethod("isOn", std::make_unique<flutter::EncodableValue>(is_on));
}

void FullScreen::Follow() {
  if (is_on_ && !IsIconic(window_)) {
    cover_screen(window_);
  }
}
