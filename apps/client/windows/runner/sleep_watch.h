#ifndef RUNNER_SLEEP_WATCH_H_
#define RUNNER_SLEEP_WATCH_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// What lib/platform/shared/computer_sleep.dart hears.
class SleepWatch {
 public:
  explicit SleepWatch(flutter::BinaryMessenger* messenger);

  // The computer sleeps when this is over: once the server knows where someone stopped, or did not answer in time.
  void Begin();

  void End();

 private:
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_SLEEP_WATCH_H_
