use std::ptr::null;

use windows_sys::Win32::Foundation::HWND;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreatePopupMenu, DestroyMenu, GetSystemMetrics, HMENU, MF_CHECKED, MF_GRAYED,
    MF_POPUP, MF_SEPARATOR, MF_STRING, PostMessageW, SM_MENUDROPALIGNMENT, SetForegroundWindow,
    TPM_LEFTALIGN, TPM_NONOTIFY, TPM_RETURNCMD, TPM_RIGHTALIGN, TPM_RIGHTBUTTON, TrackPopupMenuEx,
    WM_NULL,
};

use super::super::rules::{Row, doubled};
use crate::api::tray::TrayRowKind;
use crate::base::win;

/// Goes with the menus below it.
struct Menu(HMENU);

impl Drop for Menu {
    fn drop(&mut self) {
        // SAFETY: nobody else has the menu, and one below it is taken along.
        unsafe { DestroyMenu(self.0) };
    }
}

impl Menu {
    fn new(rows: &[Row]) -> Option<Self> {
        // SAFETY: has no preconditions.
        let menu = Self(unsafe { CreatePopupMenu() });
        if menu.0.is_null() {
            return None;
        }
        for row in rows {
            menu.append(row)?;
        }
        Some(menu)
    }

    fn append(&self, row: &Row) -> Option<()> {
        let mut flags = MF_STRING;
        if !row.enabled {
            flags |= MF_GRAYED;
        }
        if row.ticked {
            flags |= MF_CHECKED;
        }
        let text = win::wide(text_of(row));
        let below;
        let number = match row.kind {
            TrayRowKind::Line => {
                flags = MF_SEPARATOR;
                0
            }
            TrayRowKind::Group => {
                flags |= MF_POPUP;
                below = Self::new(&row.children)?;
                below.0 as usize
            }
            TrayRowKind::Plain | TrayRowKind::Tick => row.number as usize,
        };
        // SAFETY: the text is nul-terminated and copied, and both menus are alive.
        if unsafe { AppendMenuW(self.0, flags, number, text.as_ptr()) } == 0 {
            return None;
        }
        if flags & MF_POPUP != 0 {
            // From here on it belongs to the menu above.
            std::mem::forget(Self(number as HMENU));
        }
        Some(())
    }
}

fn text_of(row: &Row) -> String {
    let clean = |text: &str| doubled(&text.replace('\t', " "), '&');
    match &row.shortcut {
        Some(shortcut) => format!("{}\t{}", clean(&row.label), clean(shortcut)),
        None => clean(&row.label),
    }
}

/// Comes back when the menu is closed, with the number of what was chosen. Messages of
/// the thread go on being handled meanwhile.
pub fn track(window: HWND, x: i32, y: i32, rows: &[Row]) -> Option<i32> {
    let Some(menu) = Menu::new(rows) else {
        log::error!("the menu could not be made");
        return None;
    };
    // SAFETY: the window and the menu live until the calls are over.
    let chosen = unsafe {
        // Without these two around it, a click elsewhere leaves the menu open.
        SetForegroundWindow(window);
        let side = if GetSystemMetrics(SM_MENUDROPALIGNMENT) == 0 {
            TPM_LEFTALIGN
        } else {
            TPM_RIGHTALIGN
        };
        let flags = TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | side;
        let chosen = TrackPopupMenuEx(menu.0, flags, x, y, window, null());
        PostMessageW(window, WM_NULL, 0, 0);
        chosen
    };
    (chosen > 0).then_some(chosen)
}
