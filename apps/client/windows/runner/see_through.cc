#include "see_through.h"

#include <atomic>
#include <mutex>

using Microsoft::WRL::ComPtr;

namespace {

using MakeSurface = HRESULT(STDMETHODCALLTYPE*)(IDXGIFactory2*, IUnknown*, HWND, const DXGI_SWAP_CHAIN_DESC1*,
                                                const DXGI_SWAP_CHAIN_FULLSCREEN_DESC*, IDXGIOutput*,
                                                IDXGISwapChain1**);

// Where IDXGIFactory2 has CreateSwapChainForHwnd among its functions. That is fixed for good, as for every such
// interface.
constexpr size_t kMakeSurface = 15;

MakeSurface make_as_before = nullptr;
void (*meet_device)(IUnknown*) = nullptr;
// Null until its surface is to be seen through.
std::atomic<HWND> view_of_flutter = nullptr;
HWND listener = nullptr;
UINT news = 0;

// Flutter draws on a thread of its own.
std::mutex turn;
ComPtr<IDXGISwapChain1> surface;

bool is_made_by(IUnknown* device) {
  ComPtr<IUnknown> maker, asker;
  return SUCCEEDED(surface->GetDevice(IID_PPV_ARGS(&maker))) &&
         SUCCEEDED(device->QueryInterface(IID_PPV_ARGS(&asker))) && maker == asker;
}

HRESULT STDMETHODCALLTYPE make_surface(IDXGIFactory2* factory, IUnknown* device, HWND window,
                                       const DXGI_SWAP_CHAIN_DESC1* wish,
                                       const DXGI_SWAP_CHAIN_FULLSCREEN_DESC* full_screen, IDXGIOutput* output,
                                       IDXGISwapChain1** made) {
  meet_device(device);
  if (window != view_of_flutter) {
    return make_as_before(factory, device, window, wish, full_screen, output, made);
  }

  const std::lock_guard<std::mutex> lock(turn);
  // Flutter gives its surface back and asks for another one at every change of size. The same one goes on showing the
  // last picture until there is a new one, so nothing flashes.
  if (surface != nullptr && is_made_by(device) &&
      SUCCEEDED(surface->ResizeBuffers(0, wish->Width, wish->Height, DXGI_FORMAT_UNKNOWN, 0))) {
    return surface.CopyTo(made);
  }

  DXGI_SWAP_CHAIN_DESC1 kind = *wish;
  kind.BufferCount = 2;
  kind.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
  kind.Scaling = DXGI_SCALING_STRETCH;
  kind.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;
  const HRESULT outcome = factory->CreateSwapChainForComposition(device, &kind, nullptr, &surface);
  if (FAILED(outcome)) {
    return outcome;
  }

  PostMessage(listener, news, 0, 0);
  return surface.CopyTo(made);
}

}  // namespace

void watch_requests(void (*meet)(IUnknown* device)) {
  ComPtr<IDXGIFactory2> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) {
    return;
  }

  // All factories of this program share one table of functions.
  MakeSurface* place = reinterpret_cast<MakeSurface*>(*reinterpret_cast<void***>(factory.Get()) + kMakeSurface);
  DWORD rights;
  if (!VirtualProtect(place, sizeof(*place), PAGE_READWRITE, &rights)) {
    return;
  }

  meet_device = meet;
  make_as_before = *place;
  *place = make_surface;
  VirtualProtect(place, sizeof(*place), rights, &rights);
}

bool make_see_through(HWND view, HWND window, UINT message) {
  listener = window;
  news = message;
  view_of_flutter = view;
  return make_as_before != nullptr;
}

ComPtr<IDXGISwapChain1> see_through_surface() {
  const std::lock_guard<std::mutex> lock(turn);
  return surface;
}
