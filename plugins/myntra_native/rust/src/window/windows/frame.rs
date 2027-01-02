//! The edges of the window without the title bar of Windows. Three sides keep theirs,
//! and with them the shadow, the round corners and the handles to resize by; only the
//! top is given to the interface.

use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{HWND, LPARAM, POINT, RECT};
use windows_sys::Win32::Graphics::Dwm::{DwmExtendFrameIntoClientArea, DwmSetWindowAttribute};
use windows_sys::Win32::Graphics::Gdi::{
    BLACK_BRUSH, FillRect, GetMonitorInfoW, GetStockObject, HDC, MONITOR_DEFAULTTONEAREST,
    MONITORINFO, MonitorFromWindow, ScreenToClient,
};
use windows_sys::Win32::UI::Controls::MARGINS;
use windows_sys::Win32::UI::HiDpi::{
    AdjustWindowRectExForDpi, GetDpiForWindow, GetSystemMetricsForDpi,
};
use windows_sys::Win32::UI::Shell::{
    ABE_BOTTOM, ABE_LEFT, ABE_RIGHT, ABE_TOP, ABM_GETAUTOHIDEBAREX, APPBARDATA, SHAppBarMessage,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GWL_EXSTYLE, GWL_STYLE, GetClientRect, GetWindowLongW, HTCAPTION, HTCLIENT, HTMAXBUTTON, HTTOP,
    HTTOPLEFT, HTTOPRIGHT, NCCALCSIZE_PARAMS, SM_CXPADDEDBORDER, SM_CYSIZEFRAME, SWP_FRAMECHANGED,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOOWNERZORDER, SWP_NOSIZE, SWP_NOZORDER, SetWindowPos,
    WINDOWPOS,
};
use windows_sys::core::BOOL;

use crate::base::os_version::{self, OsVersion};
use crate::window::rules::{Point, Spot};

use super::Native;

const WINDOWS_11: OsVersion = OsVersion::new(10, 0, 22000);

/// The attribute for a dark frame. It had another number at first, and none before.
fn dark_frame_attribute(version: OsVersion) -> Option<u32> {
    match version.build {
        18985.. => Some(20),
        17763.. => Some(19),
        _ => None,
    }
}

pub fn apply_dark(native: &Native) {
    let Some(attribute) = dark_frame_attribute(os_version::current()) else {
        return;
    };
    let value = BOOL::from(native.is_dark.get());
    // SAFETY: see `Native`; a flag and its size.
    unsafe {
        DwmSetWindowAttribute(
            native.window,
            attribute,
            (&raw const value).cast(),
            size_of::<BOOL>() as u32,
        )
    };
}

/// Has Windows ask again which part of the window is its own.
pub fn apply(native: &Native) {
    let mut area = RECT::default();
    // SAFETY: see `Native`; both structures outlive the calls.
    unsafe {
        if native.is_own.get() {
            let style = GetWindowLongW(native.window, GWL_STYLE) as u32;
            let more = GetWindowLongW(native.window, GWL_EXSTYLE) as u32;
            let dpi = GetDpiForWindow(native.window);
            AdjustWindowRectExForDpi(&mut area, style, 0, more, dpi);
        }
        // Less than the whole top of the frame and an inactive window shines through.
        let margins = MARGINS {
            cyTopHeight: -area.top,
            ..Default::default()
        };
        DwmExtendFrameIntoClientArea(native.window, &margins);
        let flags = SWP_FRAMECHANGED
            | SWP_NOMOVE
            | SWP_NOSIZE
            | SWP_NOZORDER
            | SWP_NOOWNERZORDER
            | SWP_NOACTIVATE;
        SetWindowPos(native.window, null_mut(), 0, 0, 0, 0, flags);
    }
}

/// How thick the handle at an edge is, which a maximized window has off the screen.
fn grip(native: &Native) -> i32 {
    // SAFETY: see `Native`.
    unsafe {
        let dpi = GetDpiForWindow(native.window);
        GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi)
    }
}

/// Windows 10 draws the line at the top where nothing of ours is, and Windows 11 on
/// top of it.
fn line(native: &Native) -> i32 {
    let has_line =
        native.is_own.get() && !native.is_maximized() && os_version::current() < WINDOWS_11;
    i32::from(has_line)
}

/// After Windows has taken all four edges off: gives the top one back. `top` is where
/// the window begins.
pub fn give_back_the_top(native: &Native, sizes: &mut NCCALCSIZE_PARAMS, top: i32) {
    let area = &mut sizes.rgrc[0];
    if !native.is_maximized() {
        area.top = top;
        return;
    }
    area.top = top + grip(native);
    let strip = 2;
    for (edge, side) in [
        (ABE_TOP, &mut area.top),
        (ABE_LEFT, &mut area.left),
        (ABE_RIGHT, &mut area.right),
        (ABE_BOTTOM, &mut area.bottom),
    ] {
        // A taskbar that hides comes out at the edge of the screen, as long as no
        // window covers that.
        if hides_a_bar(native.window, edge) {
            let inwards = matches!(edge, ABE_TOP | ABE_LEFT);
            *side += if inwards { strip } else { -strip };
        }
    }
}

fn hides_a_bar(window: HWND, edge: u32) -> bool {
    let mut monitor = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: see `Native`; both structures say their own size and outlive the calls.
    unsafe {
        GetMonitorInfoW(
            MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
            &mut monitor,
        );
        let mut question = APPBARDATA {
            cbSize: size_of::<APPBARDATA>() as u32,
            uEdge: edge,
            rc: monitor.rcMonitor,
            ..Default::default()
        };
        SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &mut question) != 0
    }
}

/// The view leaves the line at the top free.
pub fn make_room(native: &Native, wanted: &mut WINDOWPOS) {
    let line = line(native);
    if wanted.flags & SWP_NOSIZE == 0 && wanted.flags & SWP_NOMOVE == 0 && wanted.y < line {
        wanted.cy -= line - wanted.y;
        wanted.y = line;
    }
}

/// Black lets the line that Windows draws through.
pub fn paint(native: &Native, context: HDC) {
    let mut area = RECT::default();
    // SAFETY: see `Native`; the structure outlives the calls, and the context is the
    // one Windows gave to paint with.
    unsafe {
        GetClientRect(native.window, &mut area);
        let brush = native.brush.get();
        if !brush.is_null() {
            FillRect(context, &area, brush);
        }
        area.bottom = line(native);
        if area.bottom > 0 {
            FillRect(context, &area, GetStockObject(BLACK_BRUSH));
        }
    }
}

pub fn point_of(lparam: LPARAM) -> POINT {
    POINT {
        x: i32::from(lparam as u16 as i16),
        y: i32::from((lparam >> 16) as u16 as i16),
    }
}

/// What is under the mouse, as Windows names it. `None` leaves the question to
/// Windows: outside of what belongs to the interface.
pub fn hit(native: &Native, mut at: POINT) -> Option<u32> {
    if !native.is_own.get() {
        return None;
    }
    let mut area = RECT::default();
    // SAFETY: see `Native`; both structures outlive the calls.
    unsafe {
        ScreenToClient(native.window, &mut at);
        GetClientRect(native.window, &mut area);
    }
    let is_inside = (0..area.right).contains(&at.x) && (0..area.bottom).contains(&at.y);
    if !is_inside {
        return None;
    }
    let units = native.units();
    let spot = crate::window::spot(Point {
        x: f64::from(at.x) / units,
        y: f64::from(at.y - line(native)) / units,
    });
    let grip = grip(native);
    Some(match spot {
        Spot::Maximize => HTMAXBUTTON,
        Spot::Bar if at.y < grip && !native.is_maximized() => {
            let corner = 2 * grip;
            if at.x < corner {
                HTTOPLEFT
            } else if at.x >= area.right - corner {
                HTTOPRIGHT
            } else {
                HTTOP
            }
        }
        Spot::Bar => HTCAPTION,
        Spot::Content => HTCLIENT,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dark_frame_had_three_numbers() {
        let attribute = |build| dark_frame_attribute(OsVersion::new(10, 0, build));
        assert_eq!(attribute(26100), Some(20));
        assert_eq!(attribute(18985), Some(20));
        assert_eq!(attribute(18984), Some(19));
        assert_eq!(attribute(17763), Some(19));
        assert_eq!(attribute(17134), None);
    }

    #[test]
    fn a_place_left_of_the_main_display_is_negative() {
        let at = point_of((-5i16 as u16 as isize) << 16 | (-300i16 as u16 as isize));
        assert_eq!((at.x, at.y), (-300, -5));
    }
}
