// The "hide now" keyboard shortcut. Registered with Windows by
// windows/runner/hotkey.cpp, and only while protection is running, so other
// programs keep the combination the rest of the time.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class HideHotkey {
  static const String label = 'Ctrl+Alt+H';

  static const MethodChannel _channel = MethodChannel('safescreen/hotkey');

  /// Returns false if the shortcut is unavailable, usually because another
  /// program already uses it.
  static Future<bool> register(VoidCallback onPressed) async {
    if (!Platform.isWindows) return false;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'pressed') onPressed();
    });
    try {
      return await _channel.invokeMethod<bool>('register') ?? false;
    } catch (e) {
      debugPrint('SafeScreen: could not register the shortcut: $e');
      return false;
    }
  }

  static Future<void> unregister() async {
    if (!Platform.isWindows) return;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>('unregister');
    } catch (e) {
      debugPrint('SafeScreen: could not release the shortcut: $e');
    }
  }
}
