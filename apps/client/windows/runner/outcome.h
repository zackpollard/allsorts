#ifndef RUNNER_OUTCOME_H_
#define RUNNER_OUTCOME_H_

#include <windows.h>

// Leaves with whatever went wrong. Most of what Windows does with layers and with media can only fail where a part of
// it is missing, and then all of it goes without.
#define TRY(step)                                        \
  if (const HRESULT outcome = (step); FAILED(outcome)) { \
    return outcome;                                      \
  }

#endif  // RUNNER_OUTCOME_H_
