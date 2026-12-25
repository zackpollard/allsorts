#include "graphics_watch.h"

#include <d3d11_4.h>
#include <dxgi.h>
#include <wrl/client.h>

#include <mutex>

#include "message_loop.h"
#include "see_through.h"

using Microsoft::WRL::ComPtr;

namespace {

// Longer than it takes to install a driver.
constexpr ULONGLONG kPatience = 60'000;
constexpr DWORD kStep = 250;

// A driver that is installed can go more than once. And if it is the app that makes it crash, nobody could get at the
// computer any more with a new window every second.
constexpr ULONGLONG kShortestLife = 10'000;

// Until the driver is back the screen may be smaller. Windows moves the window into that, and back a moment after.
constexpr ULONGLONG kCalm = 2'000;

HWND listener = nullptr;
UINT news = 0;
ULONGLONG start = 0;
bool had_chip = false;

// Windows has a stand-in that draws with the processor, for when there is no driver. Where it stands in for the first
// one, it does not say that it is software, so only these tell.
constexpr UINT kStandInVendor = 0x1414;
constexpr UINT kStandInDevice = 0x8C;

bool is_chip(IDXGIAdapter* adapter) {
  DXGI_ADAPTER_DESC facts;
  return SUCCEEDED(adapter->GetDesc(&facts)) &&
         !(facts.VendorId == kStandInVendor && facts.DeviceId == kStandInDevice);
}

// The first one is what Flutter takes.
bool has_chip() {
  ComPtr<IDXGIFactory1> factory;
  ComPtr<IDXGIAdapter> first;
  return SUCCEEDED(CreateDXGIFactory1(IID_PPV_ARGS(&factory))) && SUCCEEDED(factory->EnumAdapters(0, &first)) &&
         is_chip(first.Get());
}

SIZE measure_screens() { return {GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN)}; }

void watch(IUnknown* device) {
  ComPtr<IDXGIDevice> maker;
  ComPtr<IDXGIAdapter> adapter;
  had_chip = SUCCEEDED(device->QueryInterface(IID_PPV_ARGS(&maker))) && SUCCEEDED(maker->GetAdapter(&adapter)) &&
             is_chip(adapter.Get());

  ComPtr<ID3D11Device4> connection;
  HANDLE end = CreateEvent(nullptr, TRUE, FALSE, nullptr);
  DWORD number;
  HANDLE wait;
  if (SUCCEEDED(device->QueryInterface(IID_PPV_ARGS(&connection))) &&
      SUCCEEDED(connection->RegisterDeviceRemovedEvent(end, &number))) {
    RegisterWaitForSingleObject(
        &wait, end, [](void*, BOOLEAN) { PostMessage(listener, news, 0, 0); }, nullptr, INFINITE,
        WT_EXECUTEONLYONCE);
  }
}

}  // namespace

void watch_graphics(HWND window, UINT message) {
  listener = window;
  news = message;
  start = GetTickCount64();
  watch_requests([](IUnknown* device) {
    // Flutter has the same one for as long as it runs.
    static std::once_flag is_known;
    std::call_once(is_known, watch, device);
  });
}

void wait_for_graphics(const bool& is_called_off) {
  const ULONGLONG end = GetTickCount64() + kPatience;
  SIZE screens = measure_screens();
  ULONGLONG last_change = GetTickCount64();
  while (!is_called_off && GetTickCount64() < end) {
    const ULONGLONG now = GetTickCount64();
    const SIZE current = measure_screens();
    if (current.cx != screens.cx || current.cy != screens.cy || (had_chip && !has_chip())) {
      screens = current;
      last_change = now;
    }
    if (now - last_change >= kCalm && now - start >= kShortestLife) {
      return;
    }

    run_until(is_called_off, kStep);
  }
}
