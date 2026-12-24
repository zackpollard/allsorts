#include "video_layer.h"

#include <DispatcherQueue.h>
#include <dxgi1_6.h>
#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <windows.ui.composition.interop.h>
#include <wrl/wrappers/corewrappers.h>

#include <string>
#include <vector>

#include "outcome.h"
#include "see_through.h"

using ABI::Windows::UI::Composition::Desktop::ICompositorDesktopInterop;
using ABI::Windows::UI::Composition::Desktop::IDesktopWindowTarget;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
using namespace ABI::Windows::UI::Composition;

namespace {

// Whether Windows sends HDR to the display. Many can show it and have it switched off.
bool find_hdr(HMONITOR display) {
  // An older one would go on telling what was so when it was made.
  ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) {
    return false;
  }

  ComPtr<IDXGIAdapter1> card;
  for (UINT at = 0; SUCCEEDED(factory->EnumAdapters1(at, &card)); at++) {
    ComPtr<IDXGIOutput> output;
    for (UINT index = 0; SUCCEEDED(card->EnumOutputs(index, &output)); index++) {
      ComPtr<IDXGIOutput6> known;
      DXGI_OUTPUT_DESC1 facts;
      if (SUCCEEDED(output.As(&known)) && SUCCEEDED(known->GetDesc1(&facts)) && facts.Monitor == display) {
        return facts.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020;
      }
    }
  }
  return false;
}

// Makes a layer that shows [picture] all over the one it is put into.
HRESULT make_layer(ICompositor* compositor, IUnknown* picture, IVisual** made) {
  ComPtr<ICompositionBrush> brush;
  TRY(picture->QueryInterface(IID_PPV_ARGS(&brush)));
  ComPtr<ISpriteVisual> layer;
  TRY(compositor->CreateSpriteVisual(&layer));
  TRY(layer->put_Brush(brush.Get()));
  ComPtr<IVisual2> size;
  TRY(layer.As(&size));
  TRY(size->put_RelativeSizeAdjustment({1, 1}));
  return layer.CopyTo(made);
}

HRESULT show_surface(ICompositor* compositor, IUnknown* swap_chain, ICompositionSurfaceBrush* picture) {
  ComPtr<ICompositorInterop> interop;
  TRY(compositor->QueryInterface(IID_PPV_ARGS(&interop)));
  ComPtr<ICompositionSurface> surface;
  TRY(interop->CreateCompositionSurfaceForSwapChain(swap_chain, &surface));
  return picture->put_Surface(surface.Get());
}

}  // namespace

VideoLayer::VideoLayer(flutter::BinaryMessenger* messenger, HWND window, HWND view)
    : window_(window), view_(view), channel_(messenger, "client/video", &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) { Answer(call, std::move(result)); });
}

VideoLayer::~VideoLayer() = default;

void VideoLayer::Answer(const flutter::MethodCall<flutter::EncodableValue>& call,
                        std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "isInHdr") {
    LookAgain();
    return result->Success(is_in_hdr_);
  }

  HRESULT outcome = E_NOTIMPL;
  if (call.method_name() == "attach") {
    outcome = target_ == nullptr ? PutTogether() : S_OK;
  } else if (call.method_name() == "show") {
    outcome = Show(reinterpret_cast<IDXGISwapChain*>(call.arguments()->LongValue()));
  } else if (call.method_name() == "place") {
    const auto& sides = std::get<std::vector<int32_t>>(*call.arguments());
    outcome = Place({sides[0], sides[1], sides[2], sides[3]});
  } else if (call.method_name() == "clear") {
    outcome = Clear();
  }
  // mpv is told which window it is in, to know the display.
  SUCCEEDED(outcome) ? result->Success(reinterpret_cast<int64_t>(window_))
                     : result->Error("failed", "Windows says " + std::to_string(outcome));
}

HRESULT VideoLayer::PutTogether() {
  if (queue_ == nullptr) {
    // Changes of the layers go through a queue of the thread that makes them.
    TRY(CreateDispatcherQueueController({sizeof(DispatcherQueueOptions), DQTYPE_THREAD_CURRENT, DQTAT_COM_NONE},
                                        &queue_));
  }
  ComPtr<IInspectable> made;
  TRY(RoActivateInstance(HStringReference(RuntimeClass_Windows_UI_Composition_Compositor).Get(), &made));
  TRY(made.As(&compositor_));

  // Black, for the bars beside a video.
  ComPtr<ICompositionColorBrush> black;
  TRY(compositor_->CreateColorBrushWithColor({0xFF, 0, 0, 0}, &black));
  TRY(make_layer(compositor_.Get(), black.Get(), &layers_));

  // Whatever size mpv has drawn, it fills its place. So nothing jumps while mpv is told of another size.
  TRY(compositor_->CreateSurfaceBrush(&video_picture_));
  TRY(video_picture_->put_Stretch(CompositionStretch_Fill));
  ComPtr<ISpriteVisual> video;
  TRY(compositor_->CreateSpriteVisual(&video));
  ComPtr<ICompositionBrush> video_brush;
  TRY(video_picture_.As(&video_brush));
  TRY(video->put_Brush(video_brush.Get()));
  TRY(video.As(&video_));

  TRY(compositor_->CreateSurfaceBrush(&app_picture_));
  TRY(app_picture_->put_Stretch(CompositionStretch_None));
  TRY(app_picture_->put_HorizontalAlignmentRatio(0));
  TRY(app_picture_->put_VerticalAlignmentRatio(0));
  ComPtr<IVisual> app;
  TRY(make_layer(compositor_.Get(), app_picture_.Get(), &app));

  ComPtr<IContainerVisual> all;
  TRY(layers_.As(&all));
  ComPtr<IVisualCollection> children;
  TRY(all->get_Children(&children));
  TRY(children->InsertAtTop(video_.Get()));
  TRY(children->InsertAtTop(app.Get()));

  ComPtr<ICompositorDesktopInterop> desktop;
  TRY(compositor_.As(&desktop));
  ComPtr<IDesktopWindowTarget> target;
  TRY(desktop->CreateDesktopWindowTarget(window_, /*isTopmost=*/TRUE, &target));
  if (!make_see_through(view_, window_, kSurfaceMessage)) {
    return E_FAIL;
  }

  TRY(target.As(&target_));
  AskForSurface();
  return S_OK;
}

void VideoLayer::AskForSurface() {
  RECT area;
  GetClientRect(view_, &area);
  if (target_ == nullptr || see_through_surface() != nullptr || IsRectEmpty(&area)) {
    return;
  }

  // Flutter only asks Windows for one when its part of the window changes size. ShowApp takes this back, and nobody
  // sooner: Flutter draws in the last size it was given, and waits forever for a picture in the one before.
  MoveWindow(view_, 0, 0, area.right, area.bottom + 1, TRUE);
}

void VideoLayer::ShowApp() {
  const ComPtr<IDXGISwapChain1> surface = see_through_surface();
  // Any program may send this message to a window.
  if (surface == nullptr) {
    return;
  }

  // Before there is anything of the app on them, the layers would cover it.
  if (SUCCEEDED(show_surface(compositor_.Get(), surface.Get(), app_picture_.Get()))) {
    target_->put_Root(layers_.Get());
  }
  RECT area;
  GetClientRect(window_, &area);
  MoveWindow(view_, 0, 0, area.right, area.bottom, TRUE);
}

HRESULT VideoLayer::Show(IDXGISwapChain* video) { return show_surface(compositor_.Get(), video, video_picture_.Get()); }

HRESULT VideoLayer::Place(const RECT& area) {
  TRY(video_->put_Offset({static_cast<float>(area.left), static_cast<float>(area.top), 0}));
  TRY(video_->put_Size({static_cast<float>(area.right - area.left), static_cast<float>(area.bottom - area.top)}));
  return video_->put_IsVisible(true);
}

HRESULT VideoLayer::Clear() { return video_ == nullptr ? S_OK : video_->put_IsVisible(false); }

void VideoLayer::Follow() {
  if (display_ != nullptr && display_ != MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST)) {
    LookAgain();
  }
}

void VideoLayer::LookAgain() {
  display_ = MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
  const bool is_in_hdr = find_hdr(display_);
  if (is_in_hdr != is_in_hdr_) {
    is_in_hdr_ = is_in_hdr;
    channel_.InvokeMethod("isInHdr", std::make_unique<flutter::EncodableValue>(is_in_hdr));
  }
}
