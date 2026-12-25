#include "device.h"

#include <flutter/standard_method_codec.h>
#include <imm.h>
#include <shellapi.h>
#include <shlobj_core.h>
#include <windows.h>

#include <string>

#include "icon.h"
#include "next_copy.h"

namespace {

constexpr INT_PTR kLargestShellError = 32;

// On this computer only: the folder that goes along with someone to other computers would take the sign-ins there, and
// the server knows each device by an ID of its own. The environment comes first, so that a copy for tests can be told to
// keep its things elsewhere.
std::filesystem::path find_local_folder() {
  wchar_t given[MAX_PATH];
  const DWORD length = GetEnvironmentVariable(L"LOCALAPPDATA", given, MAX_PATH);
  if (length > 0 && length < MAX_PATH) {
    return given;
  }

  wchar_t* found = nullptr;
  const HRESULT outcome = SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_DEFAULT, nullptr, &found);
  std::filesystem::path folder = SUCCEEDED(outcome) ? found : L"";
  CoTaskMemFree(found);
  return folder;
}

std::string to_utf8(const std::filesystem::path& path) { return path.u8string(); }

std::wstring to_wide(const std::string& text) { return std::filesystem::u8path(text).wstring(); }

flutter::EncodableValue find_folders() {
  return flutter::EncodableMap{
      {flutter::EncodableValue("data"), flutter::EncodableValue(to_utf8(data_folder()))},
      {flutter::EncodableValue("cache"), flutter::EncodableValue(to_utf8(data_folder() / "cache"))},
  };
}

}  // namespace

std::filesystem::path data_folder() {
  static const std::filesystem::path folder = find_local_folder() / APPLICATION_ID;
  return folder;
}

Device::Device(flutter::BinaryMessenger* messenger, HWND view)
    : view_(view), channel_(messenger, "client/device", &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) { Answer(call, std::move(result)); });
}

void Device::Answer(const flutter::MethodCall<flutter::EncodableValue>& call, std::unique_ptr<Result> result) {
  if (call.method_name() == "folders") {
    return result->Success(find_folders());
  }

  if (call.method_name() == "isComingBack") {
    return result->Success(brings_back());
  }

  if (call.method_name() == "keepScreenOn") {
    return screen_.Keep(std::get<bool>(*call.arguments())) ? result->Success()
                                                           : result->Error("failed", "The system does not do it");
  }

  if (call.method_name() == "showIcon") {
    show_icon(GetAncestor(view_, GA_ROOT), std::get<std::string>(*call.arguments()));
    return result->Success();
  }

  if (call.method_name() == "close") {
    PostMessage(GetAncestor(view_, GA_ROOT), WM_CLOSE, 0, 0);
    return result->Success();
  }

  if (call.method_name() == "allowInputMethods") {
    ImmAssociateContextEx(view_, nullptr, std::get<bool>(*call.arguments()) ? IACE_DEFAULT : 0);
    return result->Success();
  }

  if (call.method_name() == "open") {
    const std::wstring page = to_wide(std::get<std::string>(*call.arguments()));
    const auto outcome =
        reinterpret_cast<INT_PTR>(ShellExecute(nullptr, L"open", page.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
    return outcome > kLargestShellError ? result->Success() : result->Error("failed", "Nothing here opens it");
  }

  result->NotImplemented();
}
