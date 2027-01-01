use windows_sys::Win32::Foundation::{HWND, LPARAM};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_MOUSE, MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MOVE,
    MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, SendInput,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowThreadProcessId, HWND_NOTOPMOST, HWND_TOPMOST, IsWindowVisible,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SetCursorPos, SetWindowPos,
};
use windows_sys::core::BOOL;

use super::{Button, Place};

pub fn raise(pid: u32) {
    // SAFETY: the callback only reads the number it is given.
    unsafe { EnumWindows(Some(lift), pid as LPARAM) };
}

/// On top of the ones that stay on top and straight back: it ends up above all the
/// others and does not stay there.
unsafe extern "system" fn lift(window: HWND, pid: LPARAM) -> BOOL {
    let mut owner = 0;
    // SAFETY: a window that is gone makes the calls fail, nothing worse.
    unsafe {
        GetWindowThreadProcessId(window, &mut owner);
        if owner as LPARAM == pid && IsWindowVisible(window) != 0 {
            for above in [HWND_TOPMOST, HWND_NOTOPMOST] {
                let flags = SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE;
                SetWindowPos(window, above, 0, 0, 0, 0, flags);
            }
        }
    }
    1
}

pub fn point(at: Place, _held: Option<Button>) {
    // SAFETY: plain numbers.
    unsafe { SetCursorPos(at.x as i32, at.y as i32) };
    // The jump alone is not a move to a window that waits for one.
    send(MOUSEEVENTF_MOVE);
}

pub fn press(_at: Place, button: Button, _nth: u8, is_down: bool) {
    send(match (button, is_down) {
        (Button::Left, true) => MOUSEEVENTF_LEFTDOWN,
        (Button::Left, false) => MOUSEEVENTF_LEFTUP,
        (Button::Right, true) => MOUSEEVENTF_RIGHTDOWN,
        (Button::Right, false) => MOUSEEVENTF_RIGHTUP,
    });
}

fn send(what: u32) {
    let mut input = INPUT {
        r#type: INPUT_MOUSE,
        ..Default::default()
    };
    input.Anonymous.mi.dwFlags = what;
    // SAFETY: one input, and its size.
    let sent = unsafe { SendInput(1, &input, size_of::<INPUT>() as i32) };
    assert_eq!(sent, 1, "the system took the mouse away");
}
