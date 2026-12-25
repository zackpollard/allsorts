#include "media_controls.h"

#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <shcore.h>
#include <shlwapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.storage.streams.h>
#include <wrl/event.h>
#include <wrl/ftm.h>
#include <wrl/wrappers/corewrappers.h>

#include <algorithm>
#include <string>
#include <vector>

#include "outcome.h"

using ABI::Windows::Foundation::ITypedEventHandler;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Implements;
using Microsoft::WRL::RuntimeClassFlags;
using Microsoft::WRL::Wrappers::HString;
using Microsoft::WRL::Wrappers::HStringReference;
using namespace ABI::Windows::Media;
using namespace ABI::Windows::Storage::Streams;

namespace {

// Windows is to be told this often how far it is, because not everything there counts on by itself.
constexpr UINT kInterval = 5'000;
// Windows counts in pieces of 100 ns.
constexpr int64_t kPiecesPerMicrosecond = 10;

struct Button {
  SystemMediaTransportControlsButton button;
  const char* name;
};
constexpr Button kButtons[] = {
    {SystemMediaTransportControlsButton_Play, "play"},         {SystemMediaTransportControlsButton_Pause, "pause"},
    {SystemMediaTransportControlsButton_Stop, "stop"},         {SystemMediaTransportControlsButton_Next, "next"},
    {SystemMediaTransportControlsButton_Previous, "previous"},
};

const flutter::EncodableValue& find(const flutter::EncodableMap& facts, const char* name) {
  return facts.at(flutter::EncodableValue(name));
}

bool find_bool(const flutter::EncodableMap& facts, const char* name) { return std::get<bool>(find(facts, name)); }

// Empty when it is not known.
HRESULT find_text(const flutter::EncodableMap& facts, const char* name, HString& text) {
  const std::string* found = std::get_if<std::string>(&find(facts, name));
  if (found == nullptr) {
    return S_OK;
  }

  const int length = static_cast<int>(found->size());
  std::wstring wide(length, L'\0');
  wide.resize(MultiByteToWideChar(CP_UTF8, 0, found->data(), length, wide.data(), length));
  return text.Set(wide.data(), static_cast<UINT>(wide.size()));
}

// Has [event] hand on what [read] finds in it. Windows calls on a thread of its own, and the app listens on another
// one.
template <typename Event, typename Read>
ComPtr<ITypedEventHandler<SystemMediaTransportControls*, Event*>> pass_to(HWND window, UINT message, Read read) {
  using Handler =
      Implements<RuntimeClassFlags<ClassicCom>, ITypedEventHandler<SystemMediaTransportControls*, Event*>, FtmBase>;
  return Callback<Handler>([=](ISystemMediaTransportControls*, auto* event) {
    PostMessage(window, message, 0, static_cast<LPARAM>(read(event)));
    return S_OK;
  });
}

}  // namespace

MediaControls::MediaControls(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window), channel_(messenger, "client/controls", &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const bool is_wanted = call.method_name() == "show";
    const HRESULT outcome = is_wanted ? Show(std::get<flutter::EncodableMap>(*call.arguments())) : Clear();
    is_shown_ = is_wanted && SUCCEEDED(outcome);
    SUCCEEDED(outcome) ? result->Success() : result->Error("failed", "Windows says " + std::to_string(outcome));
  });
}

MediaControls::~MediaControls() { Clear(); }

HRESULT MediaControls::Find() {
  ComPtr<ISystemMediaTransportControlsInterop> interop;
  TRY(RoGetActivationFactory(HStringReference(RuntimeClass_Windows_Media_SystemMediaTransportControls).Get(),
                             IID_PPV_ARGS(&interop)));
  ComPtr<ISystemMediaTransportControls> controls;
  TRY(interop->GetForWindow(window_, IID_PPV_ARGS(&controls)));
  ComPtr<ISystemMediaTransportControls2> newer;
  TRY(controls.As(&newer));

  EventRegistrationToken token;
  TRY(controls->add_ButtonPressed(pass_to<SystemMediaTransportControlsButtonPressedEventArgs>(
                                      window_, kButtonMessage,
                                      [](ISystemMediaTransportControlsButtonPressedEventArgs* event) {
                                        SystemMediaTransportControlsButton button = {};
                                        event->get_Button(&button);
                                        return button;
                                      })
                                      .Get(),
                                  &token));
  TRY(newer->add_PlaybackPositionChangeRequested(
      pass_to<PlaybackPositionChangeRequestedEventArgs>(window_, kPlaceMessage,
                                                        [](IPlaybackPositionChangeRequestedEventArgs* event) {
                                                          ABI::Windows::Foundation::TimeSpan place = {};
                                                          event->get_RequestedPlaybackPosition(&place);
                                                          return place.Duration / kPiecesPerMicrosecond;
                                                        })
          .Get(),
      &token));
  controls_ = controls;
  return S_OK;
}

HRESULT MediaControls::Show(const flutter::EncodableMap& playing) {
  if (controls_ == nullptr) {
    TRY(Find());
  }

  const double speed = std::get<double>(find(playing, "speed"));
  place_.position = find(playing, "position").LongValue();
  place_.since = GetTickCount64();
  place_.pace = find_bool(playing, "isMoving") ? speed : 0;
  place_.can_seek = find_bool(playing, "canSeek");
  // Only comes along when it is another one.
  if (const auto title = playing.find(flutter::EncodableValue("title")); title != playing.end()) {
    TRY(SetTitle(std::get<flutter::EncodableMap>(title->second)));
  }

  ComPtr<ISystemMediaTransportControls2> newer;
  TRY(controls_.As(&newer));
  TRY(newer->put_PlaybackRate(speed));
  TRY(controls_->put_IsPlayEnabled(true));
  TRY(controls_->put_IsPauseEnabled(true));
  TRY(controls_->put_IsStopEnabled(true));
  TRY(controls_->put_IsNextEnabled(find_bool(playing, "hasNext")));
  TRY(controls_->put_IsPreviousEnabled(find_bool(playing, "hasPrevious")));
  TRY(controls_->put_PlaybackStatus(find_bool(playing, "isPaused") ? MediaPlaybackStatus_Paused
                                                                   : MediaPlaybackStatus_Playing));
  TRY(controls_->put_IsEnabled(true));
  SetTimer(window_, reinterpret_cast<UINT_PTR>(this), kInterval, OnTimer);
  return TellPlace();
}

HRESULT MediaControls::SetTitle(const flutter::EncodableMap& title) {
  const auto& length = find(title, "length");
  place_.length = length.IsNull() ? 0 : length.LongValue();

  HString name, detail, album;
  TRY(find_text(title, "name", name));
  TRY(find_text(title, "detail", detail));
  TRY(find_text(title, "album", album));
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> shown;
  TRY(controls_->get_DisplayUpdater(&shown));
  TRY(shown->ClearAll());
  if (find_bool(title, "isVideo")) {
    TRY(shown->put_Type(MediaPlaybackType_Video));
    ComPtr<IVideoDisplayProperties> video;
    TRY(shown->get_VideoProperties(&video));
    TRY(video->put_Title(name.Get()));
    TRY(video->put_Subtitle(detail.Get()));
  } else {
    TRY(shown->put_Type(MediaPlaybackType_Music));
    ComPtr<IMusicDisplayProperties> music;
    TRY(shown->get_MusicProperties(&music));
    TRY(music->put_Title(name.Get()));
    TRY(music->put_Artist(detail.Get()));
    ComPtr<IMusicDisplayProperties2> newer;
    TRY(music.As(&newer));
    TRY(newer->put_AlbumTitle(album.Get()));
  }
  if (const auto* picture = std::get_if<std::vector<uint8_t>>(&find(title, "picture"))) {
    TRY(SetPicture(*picture, shown.Get()));
  }
  return shown->Update();
}

HRESULT MediaControls::SetPicture(const std::vector<uint8_t>& picture,
                                  ISystemMediaTransportControlsDisplayUpdater* shown) {
  ComPtr<IStream> memory;
  memory.Attach(SHCreateMemStream(picture.data(), static_cast<UINT>(picture.size())));
  ComPtr<IRandomAccessStream> stream;
  TRY(CreateRandomAccessStreamOverStream(memory.Get(), BSOS_DEFAULT, IID_PPV_ARGS(&stream)));
  ComPtr<IRandomAccessStreamReferenceStatics> references;
  TRY(RoGetActivationFactory(HStringReference(RuntimeClass_Windows_Storage_Streams_RandomAccessStreamReference).Get(),
                             IID_PPV_ARGS(&references)));
  ComPtr<IRandomAccessStreamReference> reference;
  TRY(references->CreateFromStream(stream.Get(), &reference));
  return shown->put_Thumbnail(reference.Get());
}

void MediaControls::OnTimer(HWND, UINT, UINT_PTR self, DWORD) { reinterpret_cast<MediaControls*>(self)->TellPlace(); }

HRESULT MediaControls::TellPlace() {
  ComPtr<IInspectable> made;
  TRY(RoActivateInstance(
      HStringReference(RuntimeClass_Windows_Media_SystemMediaTransportControlsTimelineProperties).Get(), &made));
  ComPtr<ISystemMediaTransportControlsTimelineProperties> line;
  TRY(made.As(&line));
  // Without a length there is no line, and nowhere on it to go.
  if (place_.length > 0) {
    const auto passed = static_cast<int64_t>((GetTickCount64() - place_.since) * 1'000 * place_.pace);
    const int64_t position = std::min(place_.position + passed, place_.length);
    TRY(line->put_EndTime({place_.length * kPiecesPerMicrosecond}));
    TRY(line->put_MaxSeekTime({place_.can_seek ? place_.length * kPiecesPerMicrosecond : 0}));
    TRY(line->put_Position({position * kPiecesPerMicrosecond}));
  }
  ComPtr<ISystemMediaTransportControls2> newer;
  TRY(controls_.As(&newer));
  return newer->UpdateTimelineProperties(line.Get());
}

HRESULT MediaControls::Clear() {
  if (controls_ == nullptr) {
    return S_OK;
  }

  KillTimer(window_, reinterpret_cast<UINT_PTR>(this));
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> shown;
  TRY(controls_->get_DisplayUpdater(&shown));
  TRY(shown->ClearAll());
  TRY(shown->Update());
  TRY(controls_->put_PlaybackStatus(MediaPlaybackStatus_Closed));
  return controls_->put_IsEnabled(false);
}

void MediaControls::PassOn(UINT message, LPARAM value) {
  if (message == kPlaceMessage) {
    channel_.InvokeMethod("seek", std::make_unique<flutter::EncodableValue>(static_cast<int64_t>(value)));
    return;
  }

  for (const Button& known : kButtons) {
    if (known.button == value) {
      channel_.InvokeMethod(known.name, nullptr);
    }
  }
}

// Windows keeps a press to itself that has nowhere to go. In a film that is Previous, with which the app goes to its start.
bool MediaControls::IsOffered(WPARAM key) {
  boolean is_offered = true;
  if (key == VK_MEDIA_NEXT_TRACK) {
    controls_->get_IsNextEnabled(&is_offered);
  } else if (key == VK_MEDIA_PREV_TRACK) {
    controls_->get_IsPreviousEnabled(&is_offered);
  }
  return is_offered;
}

bool MediaControls::GetsKeyFromWindows(UINT message, WPARAM key, LPARAM facts) {
  const bool is_media_key = key >= VK_MEDIA_NEXT_TRACK && key <= VK_MEDIA_PLAY_PAUSE;
  if (!is_media_key || (message != WM_KEYDOWN && message != WM_KEYUP)) {
    return false;
  }

  // Whoever got it when it went down gets the rest of that press as well, whatever began or ended meanwhile.
  if ((HIWORD(facts) & KF_REPEAT) == 0) {
    has_press_ = is_shown_ && IsOffered(key);
  }
  return has_press_;
}
