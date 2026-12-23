#include "sleep_watch.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "message_loop.h"

namespace {

// Windows waits for two seconds in all, and then sleeps whatever a program still does.
constexpr DWORD kLimit = 1'500;

}  // namespace

SleepWatch::SleepWatch(flutter::BinaryMessenger* messenger)
    : channel_(messenger, "client/sleep", &flutter::StandardMethodCodec::GetInstance()) {}

void SleepWatch::Begin() {
  // The answer may come after everyone stopped waiting for it.
  const auto is_answered = std::make_shared<bool>(false);
  const auto answer = [is_answered] { *is_answered = true; };
  channel_.InvokeMethod("sleep", nullptr,
                        std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
                            [answer](const flutter::EncodableValue*) { answer(); },
                            [answer](const std::string&, const std::string&, const flutter::EncodableValue*) { answer(); },
                            answer));
  run_until(*is_answered, kLimit);
}

void SleepWatch::End() { channel_.InvokeMethod("wake", nullptr); }
