#include "window.h"

#include <commctrl.h>
#include <dwmapi.h>

#include <string_view>

#include "flutter/generated_plugin_registrant.h"
#include "graphics_watch.h"
#include "message_loop.h"
#include "next_copy.h"
#include "resource.h"
#include "window_place.h"

namespace {

// After this the app has got stuck: telling the server where someone stopped has a shorter limit of its own.
constexpr DWORD kCloseLimit = 5'000;
constexpr int kSmallestWidth = 640;
constexpr int kSmallestHeight = 360;

constexpr UINT kGraphicsLostMessage = WM_APP + 3;

// The same as `Palette.background`, so that nobody sees an empty window before the first picture.
constexpr COLORREF kBackground = RGB(0x0A, 0x0D, 0x13);

// What versions of Windows before 20H1 call DWMWA_USE_IMMERSIVE_DARK_MODE.
constexpr DWORD kEarlierDarkMode = 19;

// The app is dark whatever the rest of the desktop is, and so is what the system draws around it.
void make_dark(HWND handle) {
  const BOOL is_dark = TRUE;
  if (FAILED(DwmSetWindowAttribute(handle, DWMWA_USE_IMMERSIVE_DARK_MODE, &is_dark, sizeof(is_dark)))) {
    DwmSetWindowAttribute(handle, kEarlierDarkMode, &is_dark, sizeof(is_dark));
  }
  // Windows 11 has the title in the colour of the page below it. Windows 10 knows nothing of that.
  DwmSetWindowAttribute(handle, DWMWA_CAPTION_COLOR, &kBackground, sizeof(kBackground));
}

// The usual ways to start a program leave it to the window how it opens.
bool is_usual(int show) { return show == SW_SHOWNORMAL || show == SW_SHOWDEFAULT || show == SW_SHOW; }

bool tells_display_is_on(LPARAM low) {
  const auto* news = reinterpret_cast<const POWERBROADCAST_SETTING*>(low);
  return IsEqualGUID(news->PowerSetting, GUID_SESSION_DISPLAY_STATUS) && news->Data[0] == PowerMonitorOn;
}

// The part of the window that Flutter draws has the keys, and is asked for the menu that goes with them. It has none, so
// that is up to the window around it. Media keys are up to Windows as long as our [controls] are there.
LRESULT CALLBACK pass_on(HWND view, UINT message, WPARAM wide, LPARAM low, UINT_PTR id, DWORD_PTR controls) {
  if (message == WM_SYSCOMMAND) {
    return SendMessage(GetParent(view), message, wide, low);
  }

  if (reinterpret_cast<MediaControls*>(controls)->GetsKeyFromWindows(message, wide, low)) {
    return DefWindowProc(view, message, wide, low);
  }

  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(view, pass_on, id);
  }
  return DefSubclassProc(view, message, wide, low);
}

void end_when_stuck() {
  // On a thread of its own, because the one of the window would be stuck too.
  PTP_TIMER timer = CreateThreadpoolTimer(
      [](PTP_CALLBACK_INSTANCE, void*, PTP_TIMER) { TerminateProcess(GetCurrentProcess(), EXIT_FAILURE); }, nullptr,
      nullptr);
  ULARGE_INTEGER delay;
  delay.QuadPart = static_cast<ULONGLONG>(-static_cast<LONGLONG>(kCloseLimit) * 10'000);
  FILETIME due = {delay.LowPart, delay.HighPart};
  SetThreadpoolTimer(timer, &due, 0, 0);
}

}  // namespace

Window::Window(int show) : show_(show) {
  HINSTANCE program = GetModuleHandle(nullptr);
  WNDCLASS kind = {};
  kind.lpfnWndProc = OnMessage;
  kind.hInstance = program;
  kind.hIcon = LoadIcon(program, MAKEINTRESOURCE(IDI_ALLSORTS));
  kind.hCursor = LoadCursor(nullptr, IDC_ARROW);
  kind.hbrBackground = CreateSolidBrush(kBackground);
  kind.lpszClassName = APPLICATION_ID;
  RegisterClass(&kind);

  WindowPlace place = WindowPlace::Load();
  if (show_ == SW_SHOWMAXIMIZED) {
    place.is_full_screen = false;
  } else if (is_usual(show_) && place.is_maximized && !place.is_full_screen) {
    show_ = SW_SHOWMAXIMIZED;
  }
  const RECT& area = place.area;
  // Without the second part, the background would be painted over the app.
  CreateWindow(kind.lpszClassName, APPLICATION_NAME, WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, area.left, area.top,
               area.right - area.left, area.bottom - area.top, nullptr, nullptr, program, this);
  make_dark(handle_);
  if (place.is_full_screen) {
    FullScreen::Begin(handle_);
  }
  AddFlutter(place);
  RegisterPowerSettingNotification(handle_, &GUID_SESSION_DISPLAY_STATUS, DEVICE_NOTIFY_WINDOW_HANDLE);
}

void Window::End() {
  full_screen_->SavePlace();
  controls_.reset();
  // Windows takes back all the rest. To take Flutter down first would be a crash whenever mpv, on threads of its own,
  // still has something to tell Dart.
  TerminateProcess(GetCurrentProcess(), EXIT_SUCCESS);
}

UINT Window::ShowMessage() {
  static const UINT message = RegisterWindowMessage(APPLICATION_ID);
  return message;
}

void Window::AddFlutter(const WindowPlace& place) {
  RECT area;
  GetClientRect(handle_, &area);
  flutter::DartProject project(L"data");
  // The newer renderer makes everything that it may ever need before the first picture, for which people would wait twice
  // as long.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  watch_graphics(handle_, kGraphicsLostMessage);
  flutter_ = std::make_unique<flutter::FlutterViewController>(area.right, area.bottom, project);
  flutter::FlutterEngine* engine = flutter_->engine();
  RegisterPlugins(engine);
  HWND view = flutter_->view()->GetNativeWindow();
  device_ = std::make_unique<Device>(engine->messenger(), view);
  full_screen_ = std::make_unique<FullScreen>(engine->messenger(), handle_, place);
  sleep_ = std::make_unique<SleepWatch>(engine->messenger());
  video_ = std::make_unique<VideoLayer>(engine->messenger(), handle_, view);
  controls_ = std::make_unique<MediaControls>(engine->messenger(), handle_);

  SetParent(view, handle_);
  SetWindowSubclass(view, pass_on, 0, reinterpret_cast<DWORD_PTR>(controls_.get()));
  MoveWindow(view, 0, 0, area.right, area.bottom, TRUE);
  // The window comes with its first picture, so nobody sees an empty one. That picture may be there already.
  engine->SetNextFrameCallback([this, place] { ShowFirst(place); });
  flutter_->ForceRedraw();
}

void Window::ShowFirst(WindowPlace place) {
  if (is_leaving_) {
    return;
  }

  ShowWindow(handle_, show_);
  if (is_next_copy()) {
    SetForegroundWindow(goes_to_front() ? handle_ : front_);
  }
  // Put away by whoever has it started. It does not know yet how it looks when someone gets it back.
  if (IsIconic(handle_) && place.is_maximized && !place.is_full_screen) {
    place.Give(handle_);
  }
}

void Window::BringForward() {
  if (IsIconic(handle_)) {
    ShowWindow(handle_, SW_RESTORE);
  }
  SetForegroundWindow(handle_);
}

void Window::Leave() {
  if (is_leaving_) {
    return;
  }

  is_leaving_ = true;
  ShowWindow(handle_, SW_HIDE);
  end_when_stuck();
  // Flutter's own way closes at once when it sees another window, such as one that a graphics driver keeps.
  constexpr std::string_view question = R"({"method":"System.requestAppExit","args":[{"type":"required"}]})";
  flutter_->engine()->messenger()->Send("flutter/platform", reinterpret_cast<const uint8_t*>(question.data()),
                                        question.size(), [this](const uint8_t*, size_t) {
                                          has_left_ = true;
                                          PostQuitMessage(EXIT_SUCCESS);
                                        });
}

void Window::LeaveNow() {
  Leave();
  run_until(has_left_, kCloseLimit);
  full_screen_->SavePlace();
}

void Window::StartAnew() {
  sleep_->Begin();
  wait_for_graphics(is_leaving_);
  if (!is_leaving_) {
    // Whoever had the window back meanwhile, or woke the PC, has the film on again.
    sleep_->Begin();
  }
  // Someone may have closed it meanwhile.
  if (is_leaving_) {
    return;
  }

  // The next copy would let this one be when it answers that it is there.
  is_leaving_ = true;
  start_next_copy(handle_);
  End();
}

LRESULT CALLBACK Window::OnMessage(HWND handle, UINT message, WPARAM wide, LPARAM low) {
  if (message == WM_NCCREATE) {
    auto* window = static_cast<Window*>(reinterpret_cast<CREATESTRUCT*>(low)->lpCreateParams);
    window->handle_ = handle;
    SetWindowLongPtr(handle, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(window));
  }

  auto* window = reinterpret_cast<Window*>(GetWindowLongPtr(handle, GWLP_USERDATA));
  if (window == nullptr || window->flutter_ == nullptr) {
    return DefWindowProc(handle, message, wide, low);
  }

  return window->Answer(message, wide, low);
}

LRESULT Window::Answer(UINT message, WPARAM wide, LPARAM low) {
  if (message == ShowMessage()) {
    if (is_leaving_) {
      return FALSE;
    }

    BringForward();
    return TRUE;
  }

  // Before Flutter, which would close it in another way.
  if (message == WM_CLOSE) {
    Leave();
    return 0;
  }

  if (auto answer = flutter_->HandleTopLevelWindowProc(handle_, message, wide, low)) {
    return *answer;
  }

  switch (message) {
    case WM_SIZE:
      MoveWindow(flutter_->view()->GetNativeWindow(), 0, 0, LOWORD(low), HIWORD(low), TRUE);
      video_->AskForSurface();
      return 0;

    case WM_SETFOCUS:
      SetFocus(flutter_->view()->GetNativeWindow());
      return 0;

    case WM_GETMINMAXINFO: {
      const UINT density = GetDpiForWindow(handle_);
      RECT smallest = {0, 0, MulDiv(kSmallestWidth, density, USER_DEFAULT_SCREEN_DPI),
                       MulDiv(kSmallestHeight, density, USER_DEFAULT_SCREEN_DPI)};
      AdjustWindowRectExForDpi(&smallest, WS_OVERLAPPEDWINDOW, FALSE, 0, density);
      reinterpret_cast<MINMAXINFO*>(low)->ptMinTrackSize = {smallest.right - smallest.left,
                                                            smallest.bottom - smallest.top};
      return 0;
    }

    case WM_DPICHANGED: {
      const RECT& area = *reinterpret_cast<const RECT*>(low);
      SetWindowPos(handle_, nullptr, area.left, area.top, area.right - area.left, area.bottom - area.top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      full_screen_->Follow();
      return 0;
    }

    case WM_MOVE:
      full_screen_->Follow();
      video_->Follow();
      break;

    case WM_DISPLAYCHANGE:
      full_screen_->Follow();
      video_->LookAgain();
      break;

    case VideoLayer::kSurfaceMessage:
      video_->ShowApp();
      return 0;

    case MediaControls::kButtonMessage:
    case MediaControls::kPlaceMessage:
      controls_->PassOn(message, low);
      return 0;

    case kGraphicsLostMessage:
      StartAnew();
      return 0;

    case WM_SYSCOMMAND: {
      const WPARAM command = wide & 0xFFF0;
      // Alt would lead to a menu that is not there: by itself it takes the next key, and with another one it beeps. Only
      // the one of the window itself is, behind the space bar.
      if (command == SC_KEYMENU && low != VK_SPACE) {
        return 0;
      }

      if (command == SC_SCREENSAVE && device_->is_screen_kept_on()) {
        return 0;
      }
      break;
    }

    case WM_FONTCHANGE:
      flutter_->engine()->ReloadSystemFonts();
      break;

    case WM_POWERBROADCAST:
      if (wide == PBT_APMSUSPEND) {
        sleep_->Begin();
      }
      // Not every time that the computer wakes up is there someone to see it.
      if (wide == PBT_APMRESUMESUSPEND) {
        sleep_->End();
      }
      // What was drawn while the display was off never got there, and it would show what was on it before.
      if (wide == PBT_POWERSETTINGCHANGE && tells_display_is_on(low)) {
        flutter_->ForceRedraw();
      }
      break;

    case WM_ENDSESSION:
      if (wide) {
        LeaveNow();
      }
      return 0;
  }
  return DefWindowProc(handle_, message, wide, low);
}
