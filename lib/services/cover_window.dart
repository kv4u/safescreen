// Asks Windows whether the blackout matches the whole desktop, and makes it
// match. The work is done by windows/runner/cover.cpp.

import 'package:flutter/services.dart';

class CoverWindow {
  static const MethodChannel _channel = MethodChannel('safescreen/cover');

  /// Whether the window paints exactly the area of all monitors together.
  static Future<bool> fits() async =>
      await _channel.invokeMethod<bool>('fits') ?? false;

  /// Resizes the window to that area. Returns whether it worked.
  static Future<bool> fit() async =>
      await _channel.invokeMethod<bool>('fit') ?? false;
}
