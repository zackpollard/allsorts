#ifndef RUNNER_VIDEO_LAYER_H_
#define RUNNER_VIDEO_LAYER_H_

#include <dxgi.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <windows.system.h>
#include <windows.ui.composition.desktop.h>
#include <windows.ui.composition.h>
#include <wrl/client.h>

#include <memory>

// The video on a layer of its own below the app, for lib/platform/windows/video_layer.dart. Windows puts the two
// together, so that the video keeps its HDR, and whoever takes a picture of the window has both.
class VideoLayer {
 public:
  // [view] is the part of the [window] that Flutter draws.
  VideoLayer(flutter::BinaryMessenger* messenger, HWND window, HWND view);
  ~VideoLayer();

  // For the window to pass on: Flutter has another surface.
  static constexpr UINT kSurfaceMessage = WM_APP;
  void ShowApp();

  // Has Flutter draw into one that can be seen through. For the window to call whenever it has another size, because
  // nothing is drawn for one that is put away.
  void AskForSurface();

  // The window may be on another display.
  void Follow();

  // The display may have HDR switched on or off.
  void LookAgain();

 private:
  void Answer(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Until then the app draws straight into the window. That stays so for whoever never plays a video.
  HRESULT PutTogether();
  HRESULT Show(IDXGISwapChain* video);
  HRESULT Place(const RECT& area);
  HRESULT Clear();

  HWND window_;
  HWND view_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;

  // Null until someone asked about it.
  HMONITOR display_ = nullptr;
  bool is_in_hdr_ = false;

  // All of these are null until the first video.
  Microsoft::WRL::ComPtr<ABI::Windows::System::IDispatcherQueueController> queue_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::ICompositor> compositor_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::ICompositionSurfaceBrush> video_picture_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::ICompositionSurfaceBrush> app_picture_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::IVisual> video_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::IVisual> layers_;
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Composition::ICompositionTarget> target_;
};

#endif  // RUNNER_VIDEO_LAYER_H_
