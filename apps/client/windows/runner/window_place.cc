#include "window_place.h"

#include <shellscalingapi.h>

#include <algorithm>
#include <optional>
#include <string>

#include "device.h"

namespace {

constexpr wchar_t kGroup[] = L"window";
constexpr int kUsualWidth = 1280;

// The part of a screen that is free for windows, and how many of its points go to an inch, which is how large
// everything is shown on it.
struct Screen {
  RECT room = {};
  int density = USER_DEFAULT_SCREEN_DPI;

  // In points of the interface, of which an inch always has as many.
  int width() const { return MulDiv(room.right - room.left, USER_DEFAULT_SCREEN_DPI, density); }
};

std::wstring file_path() { return data_folder() / L"window.ini"; }

MONITORINFO describe(HMONITOR monitor) {
  MONITORINFO facts = {sizeof(facts)};
  GetMonitorInfo(monitor, &facts);
  return facts;
}

int density_of(HMONITOR monitor) {
  UINT across = USER_DEFAULT_SCREEN_DPI;
  UINT down = USER_DEFAULT_SCREEN_DPI;
  GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &across, &down);
  return static_cast<int>(across);
}

Screen look_at(HMONITOR monitor) { return {describe(monitor).rcWork, density_of(monitor)}; }

Screen find_largest_screen() {
  Screen largest;
  EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR monitor, HDC, RECT*, LPARAM found) -> BOOL {
        const Screen screen = look_at(monitor);
        if (screen.width() > reinterpret_cast<Screen*>(found)->width()) {
          *reinterpret_cast<Screen*>(found) = screen;
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&largest));
  return largest;
}

std::optional<int> read(const wchar_t* key) {
  wchar_t text[16];
  if (GetPrivateProfileString(kGroup, key, L"", text, ARRAYSIZE(text), file_path().c_str()) == 0) {
    return std::nullopt;
  }

  return _wtoi(text);
}

void write(const wchar_t* key, int value) {
  WritePrivateProfileString(kGroup, key, std::to_wstring(value).c_str(), file_path().c_str());
}

void resize(RECT& area, int width, int height) {
  area.right = area.left + width;
  area.bottom = area.top + height;
}

// The system counts from where the part begins that is free for windows.
SIZE find_offset(const RECT& area) {
  const MONITORINFO facts = describe(MonitorFromRect(&area, MONITOR_DEFAULTTONEAREST));
  return {facts.rcWork.left - facts.rcMonitor.left, facts.rcWork.top - facts.rcMonitor.top};
}

// Two thirds of the screen in the shape of a film, in its middle.
RECT place_first(const Screen& screen) {
  const int width = std::max(screen.width() * 2 / 3, kUsualWidth);
  RECT area = {};
  resize(area, MulDiv(width, screen.density, USER_DEFAULT_SCREEN_DPI),
         MulDiv(width * 9 / 16, screen.density, USER_DEFAULT_SCREEN_DPI));
  AdjustWindowRectExForDpi(&area, WS_OVERLAPPEDWINDOW, FALSE, 0, screen.density);
  OffsetRect(&area, (screen.room.left + screen.room.right - area.right - area.left) / 2,
             (screen.room.top + screen.room.bottom - area.bottom - area.top) / 2);
  return area;
}

}  // namespace

WindowPlace WindowPlace::Of(HWND window) {
  WINDOWPLACEMENT placement = {sizeof(placement)};
  GetWindowPlacement(window, &placement);
  WindowPlace place;
  place.is_maximized = placement.showCmd == SW_SHOWMAXIMIZED ||
                       (placement.showCmd == SW_SHOWMINIMIZED && placement.flags & WPF_RESTORETOMAXIMIZED);
  if (placement.showCmd == SW_SHOWNORMAL) {
    // For one on a half of the screen, the other way only tells where it was before that.
    GetWindowRect(window, &place.area);
  } else {
    place.area = placement.rcNormalPosition;
    const SIZE offset = find_offset(place.area);
    OffsetRect(&place.area, offset.cx, offset.cy);
  }
  place.density = density_of(MonitorFromRect(&place.area, MONITOR_DEFAULTTONEAREST));
  return place;
}

WindowPlace WindowPlace::Load() {
  WindowPlace place;
  place.is_maximized = read(L"is_maximized").value_or(FALSE);
  place.is_full_screen = read(L"is_full_screen").value_or(FALSE);
  const auto x = read(L"x");
  const auto y = read(L"y");
  const int width = read(L"width").value_or(0);
  const int height = read(L"height").value_or(0);
  const int density = read(L"density").value_or(0);
  if (!x || !y || width <= 0 || height <= 0 || density <= 0) {
    const Screen screen = find_largest_screen();
    place.area = place_first(screen);
    place.density = screen.density;
  } else {
    place.area = {*x, *y, *x + width, *y + height};
    place.density = density;
  }
  place.Fit();
  return place;
}

void WindowPlace::Save() const {
  write(L"x", area.left);
  write(L"y", area.top);
  write(L"width", area.right - area.left);
  write(L"height", area.bottom - area.top);
  write(L"density", density);
  write(L"is_maximized", is_maximized);
  write(L"is_full_screen", is_full_screen);
}

void WindowPlace::Fit() {
  const Screen screen = look_at(MonitorFromRect(&area, MONITOR_DEFAULTTONEAREST));
  resize(area, MulDiv(area.right - area.left, screen.density, density),
         MulDiv(area.bottom - area.top, screen.density, density));
  density = screen.density;

  RECT room = screen.room;
  // A window beside the edge of the screen has a part of its frame beyond it, which nobody sees.
  const int border =
      GetSystemMetricsForDpi(SM_CXSIZEFRAME, density) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, density);
  InflateRect(&room, border, 0);
  room.bottom += border;
  resize(area, std::min(area.right - area.left, room.right - room.left),
         std::min(area.bottom - area.top, room.bottom - room.top));
  OffsetRect(&area, std::min(0L, room.right - area.right), std::min(0L, room.bottom - area.bottom));
  OffsetRect(&area, std::max(0L, room.left - area.left), std::max(0L, room.top - area.top));
}

void WindowPlace::Give(HWND window) {
  Fit();
  const SIZE offset = find_offset(area);
  WINDOWPLACEMENT placement = {sizeof(placement)};
  placement.rcNormalPosition = area;
  OffsetRect(&placement.rcNormalPosition, -offset.cx, -offset.cy);
  placement.flags = is_maximized ? WPF_RESTORETOMAXIMIZED : 0;
  if (IsIconic(window)) {
    placement.showCmd = SW_SHOWMINNOACTIVE;
  } else {
    placement.showCmd = is_maximized ? SW_SHOWMAXIMIZED : SW_SHOWNOACTIVATE;
  }
  SetWindowPlacement(window, &placement);
  // On its way to a screen of another scale it was given another size, to go with that. Now it is there.
  SetWindowPlacement(window, &placement);
}
