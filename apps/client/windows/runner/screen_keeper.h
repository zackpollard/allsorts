#ifndef RUNNER_SCREEN_KEEPER_H_
#define RUNNER_SCREEN_KEEPER_H_

#include <windows.h>

// Has the system leave the screen on. It shows who asks for that, and why, with `powercfg /requests`.
class ScreenKeeper {
 public:
  ScreenKeeper();
  ~ScreenKeeper();

  // Returns false when the system does not do it.
  bool Keep(bool is_on);

  bool is_on() const { return is_on_; }

 private:
  HANDLE request_;
  bool is_on_ = false;
};

#endif  // RUNNER_SCREEN_KEEPER_H_
