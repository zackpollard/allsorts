#ifndef RUNNER_NEXT_COPY_H_
#define RUNNER_NEXT_COPY_H_

#include <windows.h>

// Starts the app once more, for when this copy is of no more use. The next one waits for this one to end. Its window
// opens put away or in front if [window] is.
void start_next_copy(HWND window);

// Whether this is such a copy.
bool is_next_copy();

// Whether it has on again what the one before had. Not when that may be what makes one copy after the other go.
bool brings_back();

// Whether the window of the one before was in front.
bool goes_to_front();

#endif  // RUNNER_NEXT_COPY_H_
