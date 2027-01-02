use std::ffi::c_void;
use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{CloseHandle, HWND, LPARAM, LocalFree, RECT};
use windows_sys::Win32::System::Threading::{
    GetThreadDescription, OpenThread, THREAD_QUERY_LIMITED_INFORMATION,
};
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

#[repr(C)]
#[derive(Default)]
struct Thread {
    size: u32,
    uses: u32,
    number: u32,
    owner: u32,
    more: [u32; 3],
}

#[link(name = "kernel32")]
unsafe extern "system" {
    fn CreateToolhelp32Snapshot(what: u32, pid: u32) -> *mut c_void;
    fn Thread32First(list: *mut c_void, into: *mut Thread) -> i32;
    fn Thread32Next(list: *mut c_void, into: *mut Thread) -> i32;
    fn QueryThreadCycleTime(thread: *mut c_void, into: *mut u64) -> i32;
}

/// What our threads have used of a processor, each with its number and its name.
pub fn cycles_of(pid: u32) -> Vec<(u32, String, u64)> {
    const THREADS: u32 = 4;
    let mut found = Vec::new();
    let mut thread = Thread {
        size: size_of::<Thread>() as u32,
        ..Default::default()
    };
    // SAFETY: all that is written to outlives the calls and says its size, the handles
    // are checked and closed, and the name is given back.
    unsafe {
        let list = CreateToolhelp32Snapshot(THREADS, 0);
        let mut is_there = Thread32First(list, &mut thread);
        while is_there != 0 {
            let handle = if thread.owner == pid {
                OpenThread(THREAD_QUERY_LIMITED_INFORMATION, 0, thread.number)
            } else {
                null_mut()
            };
            if !handle.is_null() {
                let mut cycles = 0;
                let mut name = null_mut();
                QueryThreadCycleTime(handle, &mut cycles);
                if GetThreadDescription(handle, &mut name) >= 0 {
                    let length = (0..).take_while(|&nth| *name.add(nth) != 0).count();
                    let name16 = std::slice::from_raw_parts(name, length);
                    let text = String::from_utf16_lossy(name16);
                    LocalFree(name.cast());
                    if text.starts_with("myntra-") {
                        found.push((thread.number, text, cycles));
                    }
                }
                CloseHandle(handle);
            }
            is_there = Thread32Next(list, &mut thread);
        }
        CloseHandle(list);
    }
    found
}
