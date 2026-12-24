#ifndef RUNNER_WINDOW_H_
#define RUNNER_WINDOW_H_

#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <memory>

#include "device.h"
#include "full_screen.h"
#include "media_controls.h"
#include "sleep_watch.h"
#include "video_layer.h"

class Window {
 public:
  // [show] is how whoever starts the app wants to have it, such as put away.
  explicit Window(int show);

  // Ends the app, once the messages are over.
  void End();

  // Asks for the window to come to the front. The answer is false when it is about to go.
  static UINT ShowMessage();

 private:
  static LRESULT CALLBACK OnMessage(HWND handle, UINT message, WPARAM wide, LPARAM low);

  LRESULT Answer(UINT message, WPARAM wide, LPARAM low);
  // [place] is where the window comes up.
  void AddFlutter(const WindowPlace& place);
  void ShowFirst(WindowPlace place);
  void BringForward();

  // The window goes at once. Behind it the app stays for as long as it takes to tell the server where someone stopped,
  // and is ended if it got stuck.
  void Leave();

  // The system ends every program as soon as this returns.
  void LeaveNow();

  HWND handle_ = nullptr;
  int show_;
  bool is_leaving_ = false;
  bool has_left_ = false;
  std::unique_ptr<flutter::FlutterViewController> flutter_;
  std::unique_ptr<Device> device_;
  std::unique_ptr<FullScreen> full_screen_;
  std::unique_ptr<SleepWatch> sleep_;
  std::unique_ptr<VideoLayer> video_;
  std::unique_ptr<MediaControls> controls_;
};

#endif  // RUNNER_WINDOW_H_
