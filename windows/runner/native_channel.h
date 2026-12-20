#ifndef RUNNER_NATIVE_CHANNEL_H_
#define RUNNER_NATIVE_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Registers the "localchess/native" method channel (file dialogs, launching
// the updater). |window| owns the dialogs.
void RegisterNativeChannel(flutter::BinaryMessenger* messenger, HWND window);
void UnregisterNativeChannel();

#endif  // RUNNER_NATIVE_CHANNEL_H_
