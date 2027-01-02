use std::ptr::null_mut;

use windows_sys::Win32::UI::HiDpi::{GetDpiForSystem, GetDpiForWindow, GetSystemMetricsForDpi};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DestroyIcon, FindWindowW, HICON, IMAGE_ICON, LR_LOADFROMFILE, LoadImageW, SM_CXSMICON,
    SM_CYSMICON,
};

use crate::api::common::Failure;
use crate::base::{FailureKind, win};

pub struct Icon {
    /// A handle is a pointer, and a pointer cannot change threads.
    handle: usize,
    dpi: u32,
}

impl Icon {
    pub fn read(file: &str) -> Result<Self, Failure> {
        let dpi = taskbar_dpi();
        let path = win::wide(file);
        // SAFETY: the path is nul-terminated and outlives the call.
        let handle = unsafe {
            LoadImageW(
                null_mut(),
                path.as_ptr(),
                IMAGE_ICON,
                GetSystemMetricsForDpi(SM_CXSMICON, dpi),
                GetSystemMetricsForDpi(SM_CYSMICON, dpi),
                LR_LOADFROMFILE,
            )
        };
        if handle.is_null() {
            let cause = Failure::last_os("tray.icon");
            let detail = match cause.os_code {
                Some(0) => "not an icon",
                _ => &cause.detail,
            };
            let failure = Failure::new(FailureKind::Invalid, "tray.icon");
            return Err(failure.with_detail(format!("{file}: {detail}")));
        }
        Ok(Self {
            handle: handle as usize,
            dpi,
        })
    }

    pub fn handle(&self) -> HICON {
        self.handle as HICON
    }

    /// The taskbar has gone to another screen, or that screen has another scale.
    pub fn is_out_of_scale(&self) -> bool {
        self.dpi != taskbar_dpi()
    }
}

impl Drop for Icon {
    fn drop(&mut self) {
        // SAFETY: the icon came from `LoadImageW` without `LR_SHARED`, and Explorer
        // works with a copy of its own.
        unsafe { DestroyIcon(self.handle()) };
    }
}

fn taskbar_dpi() -> u32 {
    let class = win::wide("Shell_TrayWnd");
    // SAFETY: the name is nul-terminated, and a window that is gone gives 0.
    unsafe {
        let taskbar = FindWindowW(class.as_ptr(), std::ptr::null());
        match GetDpiForWindow(taskbar) {
            0 => GetDpiForSystem(),
            dpi => dpi,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows_sys::Win32::Graphics::Gdi::{BITMAP, DeleteObject, GetObjectW};
    use windows_sys::Win32::UI::WindowsAndMessaging::{GetIconInfo, ICONINFO};

    const ICONS: &str = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../../assets/images/tray/windows"
    );

    fn width_of(icon: HICON) -> i32 {
        let mut info = ICONINFO::default();
        let mut picture = BITMAP::default();
        // SAFETY: both structures outlive the calls, and the size is that of the one
        // that is filled; the two bitmaps are ours to delete.
        unsafe {
            assert_ne!(GetIconInfo(icon, &mut info), 0);
            let size = size_of::<BITMAP>() as i32;
            GetObjectW(info.hbmColor, size, (&raw mut picture).cast());
            DeleteObject(info.hbmColor);
            DeleteObject(info.hbmMask);
        }
        picture.bmWidth
    }

    #[test]
    fn every_icon_is_read_in_the_size_of_the_taskbar() {
        let dpi = taskbar_dpi();
        // SAFETY: has no preconditions.
        let size = unsafe { GetSystemMetricsForDpi(SM_CXSMICON, dpi) };
        for number in 1..=6 {
            let icon = Icon::read(&format!("{ICONS}/status_{number}.ico")).unwrap();
            assert_eq!(width_of(icon.handle()), size);
            assert!(!icon.is_out_of_scale());
        }
    }

    #[test]
    fn a_missing_icon_is_named() {
        let failure = Icon::read(r"C:\no such\icon.ico").err().unwrap();
        assert_eq!(failure.code, "tray.icon");
        assert!(failure.detail.contains(r"C:\no such\icon.ico"));
    }
}
