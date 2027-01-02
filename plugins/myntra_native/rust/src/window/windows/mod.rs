mod frame;
mod maximize;
mod menu;
mod messages;
mod session;

use std::cell::Cell;
use std::ffi::c_void;
use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{HWND, LPARAM, POINT, RECT};
use windows_sys::Win32::Graphics::Gdi::{
    CreateSolidBrush, DeleteObject, EnumDisplayMonitors, GetMonitorInfoW, HBRUSH, HDC, HMONITOR,
    InvalidateRect, MONITORINFO,
};
use windows_sys::Win32::System::Power::RegisterPowerSettingNotification;
use windows_sys::Win32::System::RemoteDesktop::{
    NOTIFY_FOR_THIS_SESSION, WTSRegisterSessionNotification,
};
use windows_sys::Win32::System::SystemServices::GUID_SESSION_DISPLAY_STATUS;
use windows_sys::Win32::UI::HiDpi::{GetDpiForMonitor, GetDpiForWindow, MDT_EFFECTIVE_DPI};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::EnableWindow;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DEVICE_NOTIFY_WINDOW_HANDLE, GWL_EXSTYLE, GetCursorPos, GetForegroundWindow, GetWindowLongW,
    GetWindowRect, HWND_NOTOPMOST, HWND_TOPMOST, IsIconic, IsWindow, IsWindowVisible, IsZoomed,
    MONITORINFOF_PRIMARY, PostQuitMessage, SW_HIDE, SW_MAXIMIZE, SW_MINIMIZE, SW_RESTORE, SW_SHOW,
    SW_SHOWMAXIMIZED, SW_SHOWMINNOACTIVE, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOOWNERZORDER,
    SWP_NOSIZE, SWP_NOZORDER, SetForegroundWindow, SetWindowPos, SetWindowTextW, ShowWindow,
    WS_EX_TOPMOST,
};
use windows_sys::core::BOOL;

use crate::api::window::{QuitReason, WindowLook};
use crate::base::main_thread::When;
use crate::base::{Failure, FailureKind, win};

use super::rules::{Display, Frame, Point};
use super::system::{Dress, Glance, System};

const USUAL_DPI: f64 = 96.0;

pub fn when() -> When {
    When::Settled
}

/// `WM_ENDSESSION` waits for the ticket itself.
pub fn answered(_reason: QuitReason, _leave: bool) {}

/// Both handles stay good for as long as the program runs: the runner never destroys
/// the window before it leaves, and a call on one that is gone fails and does nothing.
pub struct Native {
    window: HWND,
    view: HWND,
    is_own: Cell<bool>,
    /// What the window paints where the view is not, or not yet.
    brush: Cell<HBRUSH>,
    is_dark: Cell<bool>,
    /// A minimized window is far off the screen, so this is where it was before.
    frame: Cell<Frame>,
    is_held: Cell<bool>,
    maximize: maximize::Button,
    session: session::Session,
}

impl Native {
    pub fn attach(window: *mut c_void, view: *mut c_void) -> Result<Self, Failure> {
        // SAFETY: any value may be asked about.
        if unsafe { IsWindow(window) == 0 || IsWindow(view) == 0 } {
            return Err(Failure::new(FailureKind::Invalid, "window.attach"));
        }
        messages::hear(window, view)?;
        let native = Self {
            window,
            view,
            is_own: Cell::new(false),
            brush: Cell::new(null_mut()),
            is_dark: Cell::new(false),
            frame: Cell::new(outer(window)),
            is_held: Cell::new(false),
            maximize: maximize::Button::default(),
            session: session::Session::default(),
        };
        native.can_be_used(false);
        Ok(native)
    }

    fn units(&self) -> f64 {
        // SAFETY: see `Native`.
        f64::from(unsafe { GetDpiForWindow(self.window) }.max(1)) / USUAL_DPI
    }

    fn is_maximized(&self) -> bool {
        // SAFETY: see `Native`.
        unsafe { IsZoomed(self.window) != 0 }
    }

    /// A hidden window that gets the focus throws a game out of its full screen. One
    /// that is disabled cannot get it, whoever asks.
    fn can_be_used(&self, can: bool) {
        // SAFETY: see `Native`.
        unsafe { EnableWindow(self.window, can.into()) };
    }

    fn show_as(&self, command: i32) {
        self.can_be_used(true);
        // SAFETY: see `Native`.
        unsafe {
            // The first call obeys whoever started the program rather than its argument.
            ShowWindow(self.window, command);
            if IsWindowVisible(self.window) == 0
                || (command != SW_SHOWMINNOACTIVE && IsIconic(self.window) != 0)
            {
                ShowWindow(self.window, command);
            }
        }
    }

    fn set_order(&self, above: HWND) {
        let flags = SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER;
        // SAFETY: see `Native`.
        unsafe { SetWindowPos(self.window, above, 0, 0, 0, 0, flags) };
    }

    fn is_pinned(&self) -> bool {
        // SAFETY: see `Native`.
        let style = unsafe { GetWindowLongW(self.window, GWL_EXSTYLE) };
        style as u32 & WS_EX_TOPMOST != 0
    }
}

fn outer(window: HWND) -> Frame {
    let mut area = RECT::default();
    // SAFETY: see `Native`; the structure outlives the call.
    unsafe { GetWindowRect(window, &mut area) };
    of_rect(&area)
}

fn of_rect(area: &RECT) -> Frame {
    Frame::new(
        area.left.into(),
        area.top.into(),
        (area.right - area.left).into(),
        (area.bottom - area.top).into(),
    )
}

unsafe extern "system" fn collect(
    monitor: HMONITOR,
    _context: HDC,
    _area: *mut RECT,
    found: LPARAM,
) -> BOOL {
    let mut info = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    let (mut dpi, mut same) = (96, 96);
    // SAFETY: both structures outlive the calls, and `found` is the list that
    // `displays` passed on, which nobody else uses meanwhile.
    unsafe {
        if GetMonitorInfoW(monitor, &mut info) != 0 {
            GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut same);
            let scale = f64::from(dpi) / USUAL_DPI;
            (*(found as *mut Vec<Display>)).push(Display {
                area: of_rect(&info.rcMonitor),
                work_area: of_rect(&info.rcWork),
                units: scale,
                scale,
                is_main: info.dwFlags & MONITORINFOF_PRIMARY != 0,
            });
        }
    }
    1
}

impl System for Native {
    const SAVES_SCALE: bool = true;
    const TITLE: f64 = 32.0;
    const FORGETS_WHEN_HIDDEN: bool = false;

    fn glance(&self) -> Glance {
        // SAFETY: see `Native`.
        let (visible, minimized, focused) = unsafe {
            (
                IsWindowVisible(self.window) != 0,
                IsIconic(self.window) != 0,
                GetForegroundWindow() == self.window,
            )
        };
        if !minimized {
            self.frame.set(outer(self.window));
        }
        let units = self.units();
        Glance {
            visible,
            focused,
            minimized,
            maximized: self.is_maximized(),
            full_screen: false,
            pinned: self.is_pinned(),
            frame: self.frame.get(),
            units,
            scale: units,
        }
    }

    fn displays(&self) -> Vec<Display> {
        let mut found: Vec<Display> = Vec::new();
        // SAFETY: `found` outlives the call, which is the only time `collect` runs.
        unsafe {
            let found = (&raw mut found) as LPARAM;
            EnumDisplayMonitors(null_mut(), std::ptr::null(), Some(collect), found);
        }
        found
    }

    fn pointer(&self) -> Option<Point> {
        let mut at = POINT::default();
        // SAFETY: the structure outlives the call.
        (unsafe { GetCursorPos(&mut at) } != 0).then(|| Point {
            x: at.x.into(),
            y: at.y.into(),
        })
    }

    fn can_position(&self) -> bool {
        true
    }

    fn can_pin(&self) -> bool {
        true
    }

    fn is_held(&self) -> bool {
        self.is_held.get()
    }

    fn dress(&self, dress: Dress) {
        self.is_own.set(dress == Dress::Own);
        frame::apply(self);
    }

    fn set_title(&self, title: &str) {
        let title = win::wide(title);
        // SAFETY: see `Native`; the title is nul-terminated and outlives the call.
        unsafe { SetWindowTextW(self.window, title.as_ptr()) };
    }

    fn set_look(&self, look: WindowLook) {
        let [_, red, green, blue] = look.background.to_be_bytes();
        // SAFETY: a plain colour. The old brush is not in use: it is only ever passed
        // to a call that is over when it returns.
        unsafe {
            let brush = CreateSolidBrush(u32::from_le_bytes([red, green, blue, 0]));
            let old = self.brush.replace(brush);
            if !old.is_null() {
                DeleteObject(old);
            }
        }
        self.is_dark.set(look.dark);
        frame::apply_dark(self);
        // SAFETY: see `Native`.
        unsafe { InvalidateRect(self.window, std::ptr::null(), 1) };
    }

    fn place(&self, frame: Frame) {
        let flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
        let round = |length: f64| length.round() as i32;
        // On the way to a display with another scale Windows suggests a frame of its
        // own, and the window takes it.
        for _ in 0..3 {
            // SAFETY: see `Native`.
            unsafe {
                SetWindowPos(
                    self.window,
                    null_mut(),
                    round(frame.left),
                    round(frame.top),
                    round(frame.width),
                    round(frame.height),
                    flags,
                )
            };
            if outer(self.window).is_near(&frame) {
                break;
            }
        }
    }

    fn raise(&self, maximized: bool) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        let (is_minimized, is_visible) = unsafe {
            (
                IsIconic(self.window) != 0,
                IsWindowVisible(self.window) != 0,
            )
        };
        if maximized {
            self.show_as(SW_SHOWMAXIMIZED);
        } else if is_minimized {
            self.show_as(SW_RESTORE);
        } else if !is_visible {
            self.show_as(SW_SHOW);
        }
        // SAFETY: see `Native`.
        let is_in_front = unsafe {
            SetForegroundWindow(self.window);
            GetForegroundWindow() == self.window
        };
        if !is_in_front && !self.is_pinned() {
            // Windows keeps the keyboard where it is, but the window can be seen.
            self.set_order(HWND_TOPMOST);
            self.set_order(HWND_NOTOPMOST);
        }
        // SAFETY: see `Native`.
        if unsafe { IsWindowVisible(self.window) } == 0 {
            return Err(Failure::new(FailureKind::Denied, "window.show"));
        }
        Ok(())
    }

    fn conceal(&self) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { ShowWindow(self.window, SW_HIDE) };
        self.can_be_used(false);
        Ok(())
    }

    fn minimize(&self) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { ShowWindow(self.window, SW_MINIMIZE) };
        Ok(())
    }

    fn surface(&self) -> Result<(), Failure> {
        self.show_as(SW_SHOWMINNOACTIVE);
        Ok(())
    }

    fn maximize(&self) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { ShowWindow(self.window, SW_MAXIMIZE) };
        Ok(())
    }

    fn restore(&self, _frame: Frame) -> Result<(), Failure> {
        // SAFETY: see `Native`.
        unsafe { ShowWindow(self.window, SW_RESTORE) };
        Ok(())
    }

    fn leave_full_screen(&self) -> Result<(), Failure> {
        Ok(())
    }

    fn set_pinned(&self, pinned: bool) -> Result<(), Failure> {
        self.set_order(if pinned { HWND_TOPMOST } else { HWND_NOTOPMOST });
        Ok(())
    }

    fn watch_screen(&self) {
        let window = self.window;
        // SAFETY: see `Native`; the identifier is a constant.
        let (hears_session, hears_display) = unsafe {
            (
                WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION) != 0,
                RegisterPowerSettingNotification(
                    window,
                    &GUID_SESSION_DISPLAY_STATUS,
                    DEVICE_NOTIFY_WINDOW_HANDLE,
                ) != 0,
            )
        };
        if !hears_session || !hears_display {
            log::warn!(
                "the window hears of a locked screen: {hears_session}, and of one that is \
                 off: {hears_display}"
            );
        }
    }

    fn end(&self) {
        // SAFETY: has no preconditions.
        unsafe { PostQuitMessage(0) };
    }
}
