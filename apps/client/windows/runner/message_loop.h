#ifndef RUNNER_MESSAGE_LOOP_H_
#define RUNNER_MESSAGE_LOOP_H_

#include <windows.h>

// Goes on with the work of the app until [is_done], for no longer than [limit] milliseconds. For when the system waits
// for an answer that the app cannot give at once.
void run_until(const bool& is_done, DWORD limit);

#endif  // RUNNER_MESSAGE_LOOP_H_
