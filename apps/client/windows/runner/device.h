#ifndef RUNNER_DEVICE_H_
#define RUNNER_DEVICE_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <filesystem>
#include <memory>

#include "screen_keeper.h"

// Where the settings are.
std::filesystem::path data_folder();

// What lib/platform/shared/computer.dart asks of the computer.
class Device {
 public:
  explicit Device(flutter::BinaryMessenger* messenger);

  bool is_screen_kept_on() const { return screen_.is_on(); }

 private:
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  void Answer(const flutter::MethodCall<flutter::EncodableValue>& call, std::unique_ptr<Result> result);

  ScreenKeeper screen_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_DEVICE_H_
