use windows_sys::Win32::Foundation::{HWND, LPARAM, RECT};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowRect, GetWindowTextW, GetWindowThreadProcessId, IsWindowVisible,
};
use windows_sys::core::BOOL;

use super::Seen;

pub fn windows_of(pid: u32) -> Vec<Seen> {
    let mut found: Vec<HWND> = Vec::new();
    // SAFETY: `found` outlives the call, which is the only time `collect` runs.
    unsafe { EnumWindows(Some(collect), (&raw mut found) as LPARAM) };
    found
        .into_iter()
        .filter(|&window| {
            let mut owner = 0;
            // SAFETY: a window that is gone makes the calls fail, nothing worse.
            unsafe {
                GetWindowThreadProcessId(window, &mut owner);
                owner == pid && IsWindowVisible(window) != 0
            }
        })
        .map(seen)
        .collect()
}

unsafe extern "system" fn collect(window: HWND, found: LPARAM) -> BOOL {
    // SAFETY: the list that `windows_of` passed on.
    unsafe { (*(found as *mut Vec<HWND>)).push(window) };
    1
}

fn seen(window: HWND) -> Seen {
    let mut area = RECT::default();
    let mut title = [0u16; 256];
    // SAFETY: both buffers outlive the calls, and the length is that of the buffer.
    let length = unsafe {
        GetWindowRect(window, &mut area);
        GetWindowTextW(window, title.as_mut_ptr(), title.len() as i32)
    };
    let length = usize::try_from(length).unwrap_or_default();
    Seen {
        title: String::from_utf16_lossy(&title[..length]),
        left: area.left.into(),
        top: area.top.into(),
        width: (area.right - area.left).into(),
        height: (area.bottom - area.top).into(),
    }
}
