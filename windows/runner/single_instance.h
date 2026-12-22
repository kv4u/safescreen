// Keeps SafeScreen to one running copy. Two would compete for the webcam,
// which is normally exclusive, and the loser could not protect anything.

#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

// Claims the single-instance lock for this sign-in session. Returns false if
// another copy already holds it. If the lock cannot be created at all, returns
// true: an extra copy is better than no protection.
bool ClaimSingleInstance();

// Asks the copy that is already running to show its window.
void ShowRunningInstance();

// Call from the runner window's message handler. Returns true if |message| was
// another copy's request and has been handled.
bool HandleSingleInstanceMessage(HWND window, UINT message);

#endif  // RUNNER_SINGLE_INSTANCE_H_
