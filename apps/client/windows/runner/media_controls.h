#ifndef RUNNER_MEDIA_CONTROLS_H_
#define RUNNER_MEDIA_CONTROLS_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <windows.media.h>
#include <wrl/client.h>

// The media keys, and what Windows shows of what plays: beside its volume and on the lock screen.
// lib/platform/shared/host_controls.dart says what plays and hears what was asked for.
class MediaControls {
 public:
  MediaControls(flutter::BinaryMessenger* messenger, HWND window);

  // Leaves nothing behind.
  ~MediaControls();

  // For the window to pass on: someone pressed one of the buttons, or asked for another place.
  static constexpr UINT kButtonMessage = WM_APP + 1;
  static constexpr UINT kPlaceMessage = WM_APP + 2;
  void PassOn(UINT message, LPARAM value);

  // Whether this is a media key that Windows brings here by itself, whichever window is in front. If Flutter had it too,
  // one press would count twice.
  bool GetsKeyFromWindows(UINT message, WPARAM key, LPARAM facts);

 private:
  // In microseconds, and how it goes on from there: a pace of 0 stands still. A length of 0 is not known.
  struct Place {
    int64_t position;
    int64_t length;
    bool can_seek;
    double pace;
    ULONGLONG since;
  };

  static void CALLBACK OnTimer(HWND, UINT, UINT_PTR self, DWORD);

  HRESULT Find();
  HRESULT Show(const flutter::EncodableMap& playing);
  HRESULT SetTitle(const flutter::EncodableMap& title);
  HRESULT SetPicture(const std::vector<uint8_t>& picture,
                     ABI::Windows::Media::ISystemMediaTransportControlsDisplayUpdater* shown);
  HRESULT TellPlace();
  HRESULT Clear();
  bool IsOffered(WPARAM key);

  HWND window_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  // Null until something plays, and where Windows came without anything for media.
  Microsoft::WRL::ComPtr<ABI::Windows::Media::ISystemMediaTransportControls> controls_;
  Place place_ = {};
  bool is_shown_ = false;
  bool has_press_ = false;
};

#endif  // RUNNER_MEDIA_CONTROLS_H_
