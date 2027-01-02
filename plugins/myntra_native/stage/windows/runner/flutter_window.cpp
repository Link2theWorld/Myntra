#include "flutter_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <windowsx.h>

#include <cstdio>
#include <optional>

#include "flutter/generated_plugin_registrant.h"

static LRESULT HitTest(HWND window, LPARAM lparam) {
  POINT at{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
  ::ScreenToClient(window, &at);
  RECT client;
  ::GetClientRect(window, &client);
  const double scale = ::GetDpiForWindow(window) / 96.0;
  const double x = at.x / scale, y = at.y / scale, width = client.right / scale;
  if (y < 0 || y >= 40 || x < 0 || x >= width) return HTNOWHERE;
  if (y < 5 && !::IsZoomed(window)) return HTTOP;
  if (x >= width - 92 && x < width - 46) return HTMAXBUTTON;
  if (x >= 100 && x < 200) return HTCLIENT;
  return HTCAPTION;
}

static LRESULT CALLBACK ViewProc(HWND view, UINT message, WPARAM wparam,
                                 LPARAM lparam, UINT_PTR, DWORD_PTR) {
  if ((message >= 0x200 && message <= 0x20e) || message == WM_MOUSEACTIVATE ||
      (message >= 0x241 && message <= 0x257) || message == WM_MOUSELEAVE) {
    static UINT last = 0;
    if (message != last) {
      printf("view %04x %llx at %llx extra %llx\n", message,
             static_cast<unsigned long long>(wparam),
             static_cast<unsigned long long>(lparam),
             static_cast<unsigned long long>(::GetMessageExtraInfo()));
      fflush(stdout);
    }
    last = message;
  }
  if (message == WM_NCHITTEST) {
    const LRESULT hit = HitTest(::GetAncestor(view, GA_ROOT), lparam);
    if (hit != HTNOWHERE && hit != HTCLIENT) return HTTRANSPARENT;
  }
  return ::DefSubclassProc(view, message, wparam, lparam);
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             const MyntraNativeTable* native)
    : project_(project), native_(native) {}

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  native_->attach_window(GetHandle(),
                         flutter_controller_->view()->GetNativeWindow());

  ::SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(), ViewProc,
                      1, 0);
  ::SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();
  // On a slow machine that frame is sometimes over before anybody waits for it, and a
  // picture that never changes brings no other.
  this->Show();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  switch (message) {
    case WM_NCLBUTTONDOWN: case WM_NCLBUTTONUP: case WM_LBUTTONUP: case WM_SYSCOMMAND:
    case WM_ENTERSIZEMOVE: case WM_EXITSIZEMOVE: case WM_MOVING: case WM_CAPTURECHANGED:
    case WM_CANCELMODE: case WM_NCMOUSEMOVE: case WM_MOUSEMOVE: {
      static UINT last = 0;
      if (message != last) {
        printf("message %04x %llx\n", message, static_cast<unsigned long long>(wparam));
        fflush(stdout);
      }
      last = message;
    }
  }
  switch (message) {
    case WM_NCCALCSIZE:
      if (wparam) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        const LONG top = params->rgrc[0].top;
        ::DefWindowProc(hwnd, message, wparam, lparam);
        params->rgrc[0].top =
            ::IsZoomed(hwnd) ? top + ::GetSystemMetrics(SM_CYFRAME) +
                                   ::GetSystemMetrics(SM_CXPADDEDBORDER)
                             : top;
        return 0;
      }
      break;
    case WM_NCHITTEST: {
      const LRESULT hit = HitTest(hwnd, lparam);
      if (hit != HTNOWHERE) return hit;
      break;
    }
    case WM_NCRBUTTONUP:
      if (wparam == HTCAPTION) {
        const UINT command = ::TrackPopupMenu(
            ::GetSystemMenu(hwnd, FALSE), TPM_RETURNCMD | TPM_RIGHTBUTTON,
            GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam), 0, hwnd, nullptr);
        if (command != 0) ::PostMessage(hwnd, WM_SYSCOMMAND, command, 0);
        return 0;
      }
      break;
    case WM_NCLBUTTONDOWN:
      if (wparam == HTMAXBUTTON) return 0;
      break;
    case WM_NCLBUTTONUP:
      if (wparam == HTMAXBUTTON) {
        ::ShowWindow(hwnd, ::IsZoomed(hwnd) ? SW_RESTORE : SW_MAXIMIZE);
        return 0;
      }
      break;
  }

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
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
