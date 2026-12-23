// The global "hide now" shortcut, Ctrl+Alt+H.

#ifndef RUNNER_HOTKEY_H_
#define RUNNER_HOTKEY_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the "safescreen/hotkey" channel. The shortcut itself is only
// claimed when Dart asks for it.
void RegisterHotkeyChannel(flutter::BinaryMessenger* messenger, HWND window);

// Releases the shortcut and the channel. Call before the engine goes away.
void ShutdownHotkey();

// Call from the runner window's message handler. Returns true if the message
// was the shortcut and has been handled.
bool HandleHotkeyMessage(UINT message, WPARAM wparam);

#endif  // RUNNER_HOTKEY_H_
