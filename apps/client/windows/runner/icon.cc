#include "icon.h"

// Has the keys below in here, and not only their names. Those need the shell before them.
#include <initguid.h>
#include <shlobj.h>

#include <knownfolders.h>
#include <propkey.h>
#include <propvarutil.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <iterator>
#include <mutex>
#include <string_view>
#include <thread>

#include "resource.h"

namespace {

using Microsoft::WRL::ComPtr;

struct NamedIcon {
  std::string_view name;
  int id;
};

constexpr NamedIcon kIcons[] = {
    {"sunset", IDI_SUNSET},        {"seaGreen", IDI_SEA_GREEN},          {"moonlight", IDI_MOONLIGHT},
    {"coralReef", IDI_CORAL_REEF}, {"jellyfinBlue", IDI_JELLYFIN_BLUE}, {"bright", IDI_BRIGHT},
};

// Windows needs up to a second to learn of a changed shortcut, and nobody can ask it whether it has.
constexpr auto kNoticed = std::chrono::seconds(3);

std::filesystem::path find_program() {
  wchar_t path[MAX_PATH];
  GetModuleFileName(nullptr, path, MAX_PATH);
  return path;
}

void show_on_window(HWND window, int id) {
  for (const auto& [place, metric] : {std::pair{ICON_SMALL, SM_CXSMICON}, std::pair{ICON_BIG, SM_CXICON}}) {
    const int size = GetSystemMetricsForDpi(metric, GetDpiForWindow(window));
    const HANDLE icon = LoadImage(GetModuleHandle(nullptr), MAKEINTRESOURCE(id), IMAGE_ICON, size, size, LR_DEFAULTCOLOR);
    const LRESULT last = SendMessage(window, WM_SETICON, place, reinterpret_cast<LPARAM>(icon));
    if (last != 0) {
      DestroyIcon(reinterpret_cast<HICON>(last));
    }
  }
}

// The installer makes the shortcut, anew with each version. A copy that was only unpacked has none. Returns whether it is
// another one now. What somebody pinned to the taskbar is a copy, and Windows keeps the icon that it had then.
bool show_in_menu(int id) {
  wchar_t* programs = nullptr;
  const HRESULT result = SHGetKnownFolderPath(FOLDERID_Programs, KF_FLAG_DEFAULT, nullptr, &programs);
  const std::filesystem::path shortcut =
      SUCCEEDED(result) ? std::filesystem::path(programs) / APPLICATION_NAME L".lnk" : L"";
  CoTaskMemFree(programs);
  ComPtr<IShellLink> link;
  ComPtr<IPersistFile> file;
  if (FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link))) ||
      FAILED(link.As(&file)) || FAILED(file->Load(shortcut.c_str(), STGM_READWRITE))) {
    return false;
  }

  const std::filesystem::path program = find_program();
  wchar_t target[MAX_PATH] = {};
  wchar_t shown[MAX_PATH] = {};
  int number = 0;
  link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH);
  link->GetIconLocation(shown, MAX_PATH, &number);
  // An entry without an icon of its own has the first one of the program.
  const bool is_there = shown[0] == L'\0' ? id == IDI_SUNSET : number == -id && program == shown;
  std::error_code none;
  if (is_there || !std::filesystem::equivalent(target, program, none)) {
    return false;
  }

  if (FAILED(link->SetIconLocation(program.c_str(), -id)) || FAILED(file->Save(shortcut.c_str(), TRUE))) {
    return false;
  }

  SHChangeNotify(SHCNE_UPDATEITEM, SHCNF_PATHW, shortcut.c_str(), nullptr);
  return true;
}

void set_group(HWND window, const wchar_t* id) {
  ComPtr<IPropertyStore> store;
  PROPVARIANT value;
  PropVariantInit(&value);
  if ((id == nullptr || SUCCEEDED(InitPropVariantFromString(id, &value))) &&
      SUCCEEDED(SHGetPropertyStoreForWindow(window, IID_PPV_ARGS(&store)))) {
    store->SetValue(PKEY_AppUserModel_ID, value);
  }
  PropVariantClear(&value);
}

// The taskbar takes the icon from the shortcut with the ID of the app, and only when the first window with that ID comes. So
// this one leaves for a moment. Meanwhile it has a place of its own there, with its own icon.
void show_on_taskbar(HWND window) {
  set_group(window, APPLICATION_ID L".icon");
  std::this_thread::sleep_for(kNoticed);
  set_group(window, nullptr);
}

}  // namespace

void show_icon(HWND window, const std::string& name) {
  const auto* icon =
      std::find_if(std::begin(kIcons), std::end(kIcons), [&name](const NamedIcon& each) { return each.name == name; });
  if (icon == std::end(kIcons)) {
    return;
  }

  show_on_window(window, icon->id);
  // The disk may be slow, and nobody waits for it. Whoever comes last decides.
  static std::atomic<int> wanted;
  static std::mutex turn;
  wanted = icon->id;
  std::thread([window] {
    const std::lock_guard lock(turn);
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {
      return;
    }

    if (show_in_menu(wanted)) {
      show_on_taskbar(window);
    }
    CoUninitialize();
  }).detach();
}
