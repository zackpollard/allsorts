#ifndef RUNNER_NEXT_COPY_H_
#define RUNNER_NEXT_COPY_H_

#include <windows.h>

// Starts the app once more, for when this copy is of no more use. The next one waits for this one to end. Its window
// opens put away or in front if [window] is.
void start_next_copy(HWND window);

// Whether this is such a copy.
bool is_next_copy();

// Whether the window of the one before was in front.
bool goes_to_front();

#endif  // RUNNER_NEXT_COPY_H_
