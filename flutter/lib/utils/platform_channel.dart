import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/main.dart';
import 'package:flutter_hbb/common.dart';

enum SystemWindowTheme { light, dark }

/// The platform channel for RustDesk.
class RdPlatformChannel {
  RdPlatformChannel._();

  static final RdPlatformChannel _windowUtil = RdPlatformChannel._();

  static RdPlatformChannel get instance => _windowUtil;

  final MethodChannel _hostMethodChannel =
      MethodChannel("org.rustdesk.rustdesk/host");
  final MethodChannel _shortcutsInhibitChannel =
      MethodChannel("org.rustdesk.rustdesk/shortcuts_inhibit");

  /// Let this sub-window inhibit compositor shortcuts on Wayland while it has
  /// focus.
  Future<void> enableShortcutsInhibit() async {
    if (!isLinux) return;
    try {
      await _shortcutsInhibitChannel.invokeMethod("enable");
    } on MissingPluginException {
      // Builds without HAS_KEYBOARD_SHORTCUTS_INHIBIT register no channel.
    }
  }

  /// Bump the position of the mouse cursor, if applicable
  Future<bool> bumpMouse({required int dx, required int dy}) async {
    // No debug output; this call is too chatty.

    bool? result = await _hostMethodChannel
      .invokeMethod("bumpMouse", {"dx": dx, "dy": dy});

    return result ?? false;
  }

  /// Change the theme of the system window
  Future<void> changeSystemWindowTheme(SystemWindowTheme theme) {
    assert(isMacOS);
    if (kDebugMode) {
      print(
          "[Window ${kWindowId ?? 'Main'}] change system window theme to ${theme.name}");
    }
    return _hostMethodChannel
        .invokeMethod("setWindowTheme", {"themeName": theme.name});
  }

  /// Terminate .app manually.
  Future<void> terminate() {
    assert(isMacOS);
    return _hostMethodChannel.invokeMethod("terminate");
  }

  void setQuickDropDragHandler(void Function(bool dragging)? onDragStateChanged) {
    if (onDragStateChanged == null) {
      _hostMethodChannel.setMethodCallHandler(null);
      return;
    }
    _hostMethodChannel.setMethodCallHandler((call) async {
      if (call.method == "onFileDragStateChanged") {
        final args = call.arguments;
        if (args is Map && args["dragging"] is bool) {
          onDragStateChanged(args["dragging"] as bool);
        }
      }
      return null;
    });
  }

  Future<bool> startQuickDropMonitor() async {
    try {
      final res = await _hostMethodChannel.invokeMethod("startQuickDropMonitor");
      return res == true;
    } catch (e) {
      debugPrint("startQuickDropMonitor error: $e");
      return false;
    }
  }

  Future<void> stopQuickDropMonitor() async {
    try {
      await _hostMethodChannel.invokeMethod("stopQuickDropMonitor");
    } catch (e) {
      debugPrint("stopQuickDropMonitor error: $e");
    }
  }

  Future<void> showQuickDropWindow({
    required double width,
    required double height,
    bool activate = false,
    bool transparent = false,
  }) async {
    try {
      await _hostMethodChannel.invokeMethod("showQuickDropWindow", {
        "width": width,
        "height": height,
        "activate": activate,
        "transparent": transparent,
      });
    } catch (e) {
      debugPrint("showQuickDropWindow error: $e");
    }
  }

  Future<void> hideQuickDropWindow() async {
    try {
      await _hostMethodChannel.invokeMethod("hideQuickDropWindow");
    } catch (e) {
      debugPrint("hideQuickDropWindow error: $e");
    }
  }
}
