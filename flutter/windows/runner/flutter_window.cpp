#include "flutter_window.h"

#include <desktop_drop/desktop_drop_plugin.h>
#include <desktop_multi_window/desktop_multi_window_plugin.h>
#include <texture_rgba_renderer/texture_rgba_renderer_plugin_c_api.h>
#include <flutter_gpu_texture_renderer/flutter_gpu_texture_renderer_plugin_c_api.h>

#include "flutter/generated_plugin_registrant.h"

#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <memory>
#include <optional>

#include "win32_desktop.h"

namespace {

struct QuickDropMonitorState {
  HWND root_hwnd = nullptr;
  HWND view_hwnd = nullptr;
  UINT_PTR timer_id = 0;
  std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  bool mouse_was_down = false;
  bool drag_notified = false;
  bool started_inside_drop = false;
  POINT drag_start_pt = {0, 0};
  bool style_configured = false;
};

QuickDropMonitorState g_quick_drop;

UINT GetWindowDpiSafe(HWND hwnd) {
  typedef UINT(WINAPI * GetDpiForWindowProc)(HWND);
  static auto fn = reinterpret_cast<GetDpiForWindowProc>(
      GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetDpiForWindow"));
  if (fn && hwnd) {
    UINT dpi = fn(hwnd);
    if (dpi > 0) return dpi;
  }
  HDC hdc = GetDC(nullptr);
  UINT dpi = hdc ? static_cast<UINT>(GetDeviceCaps(hdc, LOGPIXELSX)) : 96;
  if (hdc) ReleaseDC(nullptr, hdc);
  return dpi > 0 ? dpi : 96;
}

UINT GetMonitorDpiSafe(HMONITOR mon, HWND fallback_hwnd) {
  typedef HRESULT(WINAPI * GetDpiForMonitorProc)(HMONITOR, int, UINT*, UINT*);
  static GetDpiForMonitorProc fn = []() -> GetDpiForMonitorProc {
    HMODULE shcore = LoadLibraryW(L"shcore.dll");
    if (!shcore) return nullptr;
    return reinterpret_cast<GetDpiForMonitorProc>(
        GetProcAddress(shcore, "GetDpiForMonitor"));
  }();
  if (fn && mon) {
    UINT dpi_x = 0, dpi_y = 0;
    // MDT_EFFECTIVE_DPI = 0
    if (SUCCEEDED(fn(mon, 0, &dpi_x, &dpi_y)) && dpi_x > 0) {
      return dpi_x;
    }
  }
  return GetWindowDpiSafe(fallback_hwnd);
}

void NotifyQuickDropDragState(bool dragging) {
  if (g_quick_drop.drag_notified == dragging) return;
  g_quick_drop.drag_notified = dragging;
  if (!g_quick_drop.channel) return;
  flutter::EncodableMap args;
  args[flutter::EncodableValue("dragging")] = flutter::EncodableValue(dragging);
  g_quick_drop.channel->InvokeMethod(
      "onFileDragStateChanged",
      std::make_unique<flutter::EncodableValue>(args));
}

void StopQuickDropMonitor() {
  if (g_quick_drop.timer_id != 0) {
    KillTimer(nullptr, g_quick_drop.timer_id);
    g_quick_drop.timer_id = 0;
  }
  g_quick_drop.mouse_was_down = false;
  g_quick_drop.drag_notified = false;
  g_quick_drop.started_inside_drop = false;
  g_quick_drop.channel.reset();
}

bool IsOleDragWindowActive() {
  // Explorer keeps a hidden SysDragImage window around after its first drag.
  HWND drag_hwnd = FindWindowW(L"SysDragImage", nullptr);
  if (drag_hwnd != nullptr && IsWindowVisible(drag_hwnd)) {
    return true;
  }
  drag_hwnd = FindWindowW(L"DragWindow", nullptr);
  return drag_hwnd != nullptr && IsWindowVisible(drag_hwnd);
}

void CALLBACK QuickDropTimerProc(HWND, UINT, UINT_PTR, DWORD) {
  if (!g_quick_drop.channel || !g_quick_drop.root_hwnd ||
      !IsWindow(g_quick_drop.root_hwnd)) {
    StopQuickDropMonitor();
    return;
  }

  const bool lbutton_down = (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
  POINT pt = {0, 0};
  if (!GetCursorPos(&pt)) return;

  if (lbutton_down) {
    if (!g_quick_drop.mouse_was_down) {
      g_quick_drop.mouse_was_down = true;
      g_quick_drop.drag_start_pt = pt;
      HWND start_wnd = WindowFromPoint(pt);
      HWND start_root = start_wnd ? GetAncestor(start_wnd, GA_ROOT) : nullptr;
      g_quick_drop.started_inside_drop =
          (start_root != nullptr && start_root == g_quick_drop.root_hwnd);
    }

    if (g_quick_drop.started_inside_drop) {
      return;
    }

    const int dx = pt.x - g_quick_drop.drag_start_pt.x;
    const int dy = pt.y - g_quick_drop.drag_start_pt.y;
    const bool moved = (dx * dx + dy * dy) >= (14 * 14);
    if (!moved) {
      return;
    }

    const bool should_show = IsOleDragWindowActive();
    if (should_show) {
      NotifyQuickDropDragState(true);
    }
  } else {
    if (g_quick_drop.mouse_was_down) {
      g_quick_drop.mouse_was_down = false;
      g_quick_drop.started_inside_drop = false;
      if (g_quick_drop.drag_notified) {
        NotifyQuickDropDragState(false);
      }
    }
  }
}

void ConfigureQuickDropWindowStyle(HWND root_hwnd) {
  if (!root_hwnd || !IsWindow(root_hwnd)) return;
  LONG_PTR style = GetWindowLongPtrW(root_hwnd, GWL_STYLE);
  style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX |
             WS_SYSMENU | WS_BORDER | WS_DLGFRAME);
  style |= WS_POPUP;
  SetWindowLongPtrW(root_hwnd, GWL_STYLE, style);

  LONG_PTR ex_style = GetWindowLongPtrW(root_hwnd, GWL_EXSTYLE);
  ex_style &= ~WS_EX_APPWINDOW;
  ex_style |= (WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
  SetWindowLongPtrW(root_hwnd, GWL_EXSTYLE, ex_style);
}

void ShowQuickDropWindowNative(HWND root_hwnd, double logical_w,
                               double logical_h, bool activate, bool transparent) {
  if (!root_hwnd || !IsWindow(root_hwnd)) return;
  if (!g_quick_drop.style_configured || g_quick_drop.root_hwnd != root_hwnd) {
    ConfigureQuickDropWindowStyle(root_hwnd);
    g_quick_drop.root_hwnd = root_hwnd;
    g_quick_drop.style_configured = true;
  }

  LONG_PTR ex_style = GetWindowLongPtrW(root_hwnd, GWL_EXSTYLE);
  SetWindowLongPtrW(root_hwnd, GWL_EXSTYLE, ex_style | WS_EX_LAYERED);
  SetLayeredWindowAttributes(root_hwnd, 0, transparent ? 96 : 255, LWA_ALPHA);

  POINT pt = {0, 0};
  GetCursorPos(&pt);
  HMONITOR mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
  if (!mon) {
    mon = MonitorFromWindow(root_hwnd, MONITOR_DEFAULTTOPRIMARY);
  }
  MONITORINFO mi = {};
  mi.cbSize = sizeof(mi);
  RECT work = {0, 0, 1280, 720};
  if (mon && GetMonitorInfoW(mon, &mi)) {
    work = mi.rcWork;
  }

  const double scale =
      static_cast<double>(GetMonitorDpiSafe(mon, root_hwnd)) / 96.0;
  const int phys_w = std::max(120, static_cast<int>(std::lround(logical_w * scale)));
  const int phys_h = std::max(80, static_cast<int>(std::lround(logical_h * scale)));
  const int margin = static_cast<int>(std::lround(20.0 * scale));
  const int x = std::max(static_cast<int>(work.left),
                         static_cast<int>(work.right) - phys_w - margin);
  const int y = std::max(static_cast<int>(work.top),
                         static_cast<int>(work.bottom) - phys_h - margin);

  UINT flags = SWP_FRAMECHANGED | SWP_SHOWWINDOW;
  if (!activate) {
    flags |= SWP_NOACTIVATE;
  }
  SetWindowPos(root_hwnd, HWND_TOPMOST, x, y, phys_w, phys_h, flags);
  ShowWindow(root_hwnd, activate ? SW_SHOW : SW_SHOWNOACTIVATE);
}

void HideQuickDropWindowNative(HWND root_hwnd) {
  if (!root_hwnd || !IsWindow(root_hwnd)) return;
  ShowWindow(root_hwnd, SW_HIDE);
}

void RegisterHostChannel(flutter::BinaryMessenger* messenger, HWND view_hwnd) {
  // The handler stays registered on the messenger after this channel goes out of
  // scope and is freed with the engine, so nothing outlives the window.
  flutter::MethodChannel<> channel(
      messenger, "org.rustdesk.rustdesk/host",
      &flutter::StandardMethodCodec::GetInstance());

  channel.SetMethodCallHandler(
      [messenger, view_hwnd](
          const flutter::MethodCall<>& call,
          std::unique_ptr<flutter::MethodResult<>> result) {
        const auto& method = call.method_name();
        if (method == "bumpMouse") {
          auto arguments = call.arguments();
          int dx = 0, dy = 0;

          if (arguments && std::holds_alternative<flutter::EncodableMap>(*arguments)) {
            auto argsMap = std::get<flutter::EncodableMap>(*arguments);
            auto dxIt = argsMap.find(flutter::EncodableValue("dx"));
            auto dyIt = argsMap.find(flutter::EncodableValue("dy"));
            if ((dxIt != argsMap.end()) && std::holds_alternative<int>(dxIt->second)) {
              dx = std::get<int>(dxIt->second);
            }
            if ((dyIt != argsMap.end()) && std::holds_alternative<int>(dyIt->second)) {
              dy = std::get<int>(dyIt->second);
            }
          } else if (arguments && std::holds_alternative<flutter::EncodableList>(*arguments)) {
            auto argsList = std::get<flutter::EncodableList>(*arguments);
            if ((argsList.size() >= 1) && std::holds_alternative<int>(argsList[0])) {
              dx = std::get<int>(argsList[0]);
            }
            if ((argsList.size() >= 2) && std::holds_alternative<int>(argsList[1])) {
              dy = std::get<int>(argsList[1]);
            }
          }

          bool succeeded = Win32Desktop::BumpMouse(dx, dy);
          result->Success(succeeded);
        } else if (method == "startQuickDropMonitor") {
          HWND root_hwnd = view_hwnd ? GetAncestor(view_hwnd, GA_ROOT) : nullptr;
          StopQuickDropMonitor();
          g_quick_drop.view_hwnd = view_hwnd;
          g_quick_drop.root_hwnd = root_hwnd;
          g_quick_drop.channel =
              std::make_shared<flutter::MethodChannel<flutter::EncodableValue>>(
                  messenger, "org.rustdesk.rustdesk/host",
                  &flutter::StandardMethodCodec::GetInstance());
          g_quick_drop.style_configured = false;
          if (root_hwnd) {
            ConfigureQuickDropWindowStyle(root_hwnd);
            g_quick_drop.style_configured = true;
            g_quick_drop.timer_id = SetTimer(nullptr, 0, 60, QuickDropTimerProc);
          }
          const bool started =
              (g_quick_drop.root_hwnd != nullptr && g_quick_drop.timer_id != 0);
          if (!started) {
            StopQuickDropMonitor();
          }
          result->Success(started);
        } else if (method == "stopQuickDropMonitor") {
          if (g_quick_drop.view_hwnd == nullptr ||
              g_quick_drop.view_hwnd == view_hwnd) {
            StopQuickDropMonitor();
          }
          result->Success(true);
        } else if (method == "showQuickDropWindow") {
          double width = 260.0;
          double height = 150.0;
          bool activate = false;
          bool transparent = false;
          auto arguments = call.arguments();
          if (arguments && std::holds_alternative<flutter::EncodableMap>(*arguments)) {
            const auto& argsMap = std::get<flutter::EncodableMap>(*arguments);
            auto wIt = argsMap.find(flutter::EncodableValue("width"));
            auto hIt = argsMap.find(flutter::EncodableValue("height"));
            auto aIt = argsMap.find(flutter::EncodableValue("activate"));
            auto tIt = argsMap.find(flutter::EncodableValue("transparent"));
            if (wIt != argsMap.end()) {
              if (std::holds_alternative<double>(wIt->second)) {
                width = std::get<double>(wIt->second);
              } else if (std::holds_alternative<int>(wIt->second)) {
                width = static_cast<double>(std::get<int>(wIt->second));
              }
            }
            if (hIt != argsMap.end()) {
              if (std::holds_alternative<double>(hIt->second)) {
                height = std::get<double>(hIt->second);
              } else if (std::holds_alternative<int>(hIt->second)) {
                height = static_cast<double>(std::get<int>(hIt->second));
              }
            }
            if (aIt != argsMap.end() && std::holds_alternative<bool>(aIt->second)) {
              activate = std::get<bool>(aIt->second);
            }
            if (tIt != argsMap.end() && std::holds_alternative<bool>(tIt->second)) {
              transparent = std::get<bool>(tIt->second);
            }
          }
          HWND root_hwnd = view_hwnd ? GetAncestor(view_hwnd, GA_ROOT) : nullptr;
          ShowQuickDropWindowNative(root_hwnd, width, height, activate, transparent);
          result->Success(true);
        } else if (method == "hideQuickDropWindow") {
          HWND root_hwnd = view_hwnd ? GetAncestor(view_hwnd, GA_ROOT) : nullptr;
          HideQuickDropWindowNative(root_hwnd);
          result->Success(true);
        } else {
          result->NotImplemented();
        }
      });
}

// If the window is resized between the creation of the Flutter surface and the
// present of the first frame - which is what the PowerToys FancyZones option
// "Move newly created windows to their last known zone" does - the embedder's
// resize synchronization enters kResizeStarted and from then on only presents
// frames that match the new size. A frame already generated for the old size
// is rejected, nothing schedules a matching one, and the window stays white
// until a real resize re-enters OnWindowSizeChanged, which resets the resize
// target and resends the window metrics. That is why minimize/restore heals
// it; ForceChildRefresh() below does the same programmatically.
// https://github.com/rustdesk/rustdesk/issues/6756
// https://github.com/flutter/flutter/issues/159630
//
// The timer below drives that recovery. Two subtleties, verified against the
// embedder sources (identical in 3.24.5 and 3.44.0):
// - FlutterViewController::ForceRedraw() only schedules a frame when NO resize
//   is pending (resize_status_ == kDone), so it cannot heal the wedge above.
//   It is kept as a cheap first kick for the case it was designed for: a
//   window created hidden and shown later, with nothing scheduling a frame.
// - The SetNextFrameCallback used to detect the first frame fires when a frame
//   is GENERATED (raster thread), even if the resize gate then rejects its
//   present. So it must not be the only stop condition: one final
//   ForceChildRefresh() is issued to guarantee a present at the current size.
//   Note this premise is not load-bearing, and the redundancy is deliberate:
//   if the callback in fact only fired on a successful present, then
//   first_frame_rendered_ would stay false and the timer below would keep
//   nudging until it healed.
// This also relies on HandleTopLevelWindowProc not consuming WM_TIMER (no
// plugin registers a delegate for it today).
constexpr UINT_PTR kForceRedrawTimerId = 0xFB15;
constexpr UINT kForceRedrawIntervalMs = 200;
// Give up eventually (with a log), so a genuinely stuck engine doesn't keep a
// timer alive forever. 25 * 200ms covers slow starts comfortably.
constexpr UINT kForceRedrawMaxTries = 25;
// The first ticks use the cheap ForceRedraw(); later ticks use
// ForceChildRefresh(), which may block the platform thread for up to 2x100ms
// per call (each nudge re-enters the 100ms resize wait).
constexpr UINT kForceRedrawCheapTries = 2;

// A nonzero intermediate width can time out before Flutter resizes its surface.
// Restoring the old width then leaves that intermediate resize pending. Zero
// width resends metrics without creating a new resize target, as in the plugin.
void ForceChildRefresh(HWND child) {
  if (!child) {
    return;
  }
  // FancyZones can queue a hide before the Flutter view is reparented.
  if ((GetWindowLongPtr(child, GWL_STYLE) & WS_VISIBLE) == 0) {
    ShowWindow(child, SW_SHOWNA);
  }
  RECT rect;
  GetWindowRect(child, &rect);
  LONG width = rect.right - rect.left;
  LONG height = rect.bottom - rect.top;
  SetWindowPos(child, nullptr, 0, 0, 0, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
  SetWindowPos(child, nullptr, 0, 0, width, height,
               SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_NOMOVE | SWP_FRAMECHANGED);
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  RegisterHostChannel(
      flutter_controller_->engine()->messenger(),
      flutter_controller_->view()->GetNativeWindow());

  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    auto *registry = flutter_view_controller->engine();
    DesktopDropPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("DesktopDropPlugin"));
    TextureRgbaRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("TextureRgbaRendererPlugin"));
    FlutterGpuTextureRendererPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("FlutterGpuTextureRendererPluginCApi"));
    RegisterHostChannel(
        registry->messenger(),
        flutter_view_controller->view()->GetNativeWindow());
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // See the comment on kForceRedrawTimerId above.
  flutter_controller_->engine()->SetNextFrameCallback(
      [this]() { first_frame_rendered_ = true; });
  SetTimer(GetHandle(), kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);

  return true;
}

void FlutterWindow::OnDestroy() {
  StopQuickDropMonitor();
  KillTimer(GetHandle(), kForceRedrawTimerId);
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_TIMER:
      if (wparam == kForceRedrawTimerId) {
        if (!flutter_controller_) {
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (first_frame_rendered_) {
          // A frame was generated, which does not mean it was presented: if a
          // resize was pending, the gate rejected it (see the comment on
          // kForceRedrawTimerId). One child refresh guarantees a present at the
          // current size. Unconditional because gating it bought nothing: the
          // WM_SIZE that CreateWindow() sends already arrives before the first
          // frame, so the flag this used to check was always set by the time we
          // got here. Doing it unconditionally is safe either way - at worst it
          // is one extra nudge, and it is cheap once the engine is running.
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (++force_redraw_tries_ > kForceRedrawMaxTries) {
          // Not std::cerr: the runner only attaches a console when started from
          // one or under a debugger (see main.cpp), and this fires on end-user
          // machines. OutputDebugString is readable with DebugView there.
          OutputDebugStringA(
              "rustdesk: Flutter window did not render its first frame, "
              "giving up.\n");
          KillTimer(hwnd, kForceRedrawTimerId);
        } else if (force_redraw_tries_ <= kForceRedrawCheapTries) {
          flutter_controller_->ForceRedraw();
        } else {
          ForceChildRefresh(flutter_controller_->view()->GetNativeWindow());
        }
        return 0;
      }
      break;
    case WM_SHOWWINDOW:
      // A window created hidden (e.g. the connection manager) may be shown
      // long after the creation-time force-redraw timer has given up, and
      // FancyZones moves windows exactly when they are shown. Re-arm the
      // protection if the first frame still hasn't been rendered by now (see
      // kForceRedrawTimerId).
      if (wparam == TRUE && !first_frame_rendered_ && flutter_controller_) {
        force_redraw_tries_ = 0;
        SetTimer(hwnd, kForceRedrawTimerId, kForceRedrawIntervalMs, nullptr);
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
