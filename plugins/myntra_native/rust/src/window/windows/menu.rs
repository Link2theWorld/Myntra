//! The menu of the window, which Windows does not open by itself on a title bar that
//! is not its own.

use windows_sys::Win32::Foundation::{POINT, RECT};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnableMenuItem, GetSystemMenu, GetWindowRect, MF_BYCOMMAND, MF_ENABLED, MF_GRAYED,
    PostMessageW, SC_CLOSE, SC_MAXIMIZE, SC_MINIMIZE, SC_MOVE, SC_RESTORE, SC_SIZE,
    SetMenuDefaultItem, TPM_RETURNCMD, TPM_RIGHTBUTTON, TrackPopupMenu, WM_SYSCOMMAND,
};

use super::Native;

/// Opened as a task of its own: nothing else of the window runs until it closes.
pub fn open(at: Option<POINT>) {
    crate::window::tell(move |window| show(&window.system, at));
}

fn show(native: &Native, at: Option<POINT>) {
    let is_maximized = native.is_maximized();
    // SAFETY: see `Native`; the menu belongs to the window, and the structures outlive
    // the calls.
    unsafe {
        let menu = GetSystemMenu(native.window, 0);
        if menu.is_null() {
            return;
        }
        for (command, is_possible) in [
            (SC_RESTORE, is_maximized),
            (SC_MOVE, !is_maximized),
            (SC_SIZE, !is_maximized),
            (SC_MINIMIZE, true),
            (SC_MAXIMIZE, !is_maximized),
        ] {
            let state = if is_possible { MF_ENABLED } else { MF_GRAYED };
            EnableMenuItem(menu, command, MF_BYCOMMAND | state);
        }
        SetMenuDefaultItem(menu, SC_CLOSE, 0);
        let at = at.unwrap_or_else(|| {
            let mut area = RECT::default();
            GetWindowRect(native.window, &mut area);
            let bar = crate::window::bar_height() * native.units();
            POINT {
                x: area.left,
                y: area.top + bar.round() as i32,
            }
        });
        let flags = TPM_RETURNCMD | TPM_RIGHTBUTTON;
        let chosen = TrackPopupMenu(menu, flags, at.x, at.y, 0, native.window, std::ptr::null());
        if let Ok(command @ 1..) = usize::try_from(chosen) {
            PostMessageW(native.window, WM_SYSCOMMAND, command, 0);
        }
    }
}
