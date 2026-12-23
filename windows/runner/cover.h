// Keeps the blackout matched to the whole desktop.

#ifndef RUNNER_COVER_H_
#define RUNNER_COVER_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the "safescreen/cover" channel.
void RegisterCoverChannel(flutter::BinaryMessenger* messenger, HWND window);

// Releases the channel. Call before the engine goes away.
void ShutdownCover();

#endif  // RUNNER_COVER_H_
