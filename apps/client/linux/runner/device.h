#ifndef RUNNER_DEVICE_H_
#define RUNNER_DEVICE_H_

#include <flutter_linux/flutter_linux.h>

#include <string>

#include "screen_keeper.h"

// Where the settings are.
std::string data_folder();

// What lib/platform/shared/computer.dart asks of the computer.
class Device {
 public:
  Device(FlView* view, GtkWindow* window);
  ~Device();

 private:
  static void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer self);

  FlMethodResponse* Answer(const gchar* method, FlValue* value);

  GtkWindow* window_;
  ScreenKeeper screen_;
  FlMethodChannel* channel_;
};

#endif  // RUNNER_DEVICE_H_
