//! What Windows says to the window and to the view in it, ahead of the runner and of
//! Flutter.

use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows_sys::Win32::System::Power::POWERBROADCAST_SETTING;
use windows_sys::Win32::System::SystemServices::GUID_SESSION_DISPLAY_STATUS;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::VK_SPACE;
use windows_sys::Win32::UI::Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    GetCursorPos, HTCAPTION, HTCLIENT, HTTRANSPARENT, MINMAXINFO, NCCALCSIZE_PARAMS,
    PBT_POWERSETTINGCHANGE, PostMessageW, SC_KEYMENU, WINDOWPOS, WM_ACTIVATE, WM_CLOSE,
    WM_DISPLAYCHANGE, WM_DPICHANGED, WM_DWMCOLORIZATIONCOLORCHANGED, WM_DWMCOMPOSITIONCHANGED,
    WM_ENDSESSION, WM_ENTERSIZEMOVE, WM_ERASEBKGND, WM_EXITSIZEMOVE, WM_GETMINMAXINFO,
    WM_MOUSEMOVE, WM_NCACTIVATE, WM_NCCALCSIZE, WM_NCDESTROY, WM_NCHITTEST, WM_NCLBUTTONDOWN,
    WM_NCRBUTTONUP, WM_POWERBROADCAST, WM_QUERYENDSESSION, WM_SETFOCUS, WM_SHOWWINDOW, WM_SYSCHAR,
    WM_SYSCOMMAND, WM_SYSKEYDOWN, WM_WINDOWPOSCHANGED, WM_WINDOWPOSCHANGING, WM_WTSSESSION_CHANGE,
    WTS_CONSOLE_CONNECT, WTS_CONSOLE_DISCONNECT, WTS_REMOTE_CONNECT, WTS_REMOTE_DISCONNECT,
    WTS_SESSION_LOCK, WTS_SESSION_UNLOCK,
};

use crate::base::Failure;
use crate::window::rules::{Dark, SMALLEST};
use crate::window::{Window, with};

use super::{Native, frame, maximize, menu, session};

const NUMBER: usize = 1;
const SPACE: usize = VK_SPACE as usize;

#[derive(Clone, Copy)]
pub struct Message {
    pub window: HWND,
    pub id: u32,
    pub wparam: WPARAM,
    pub lparam: LPARAM,
}

impl Message {
    /// What the runner, Flutter and Windows make of it.
    fn pass_on(&self) -> LRESULT {
        // SAFETY: only ever called while this very message is being answered.
        unsafe { DefSubclassProc(self.window, self.id, self.wparam, self.lparam) }
    }
}

pub fn hear(window: HWND, view: HWND) -> Result<(), Failure> {
    // SAFETY: both are windows of this thread, and the functions live as long as the
    // program does.
    let heard = unsafe {
        SetWindowSubclass(window, Some(on_window), NUMBER, 0) != 0
            && SetWindowSubclass(view, Some(on_view), NUMBER, 0) != 0
    };
    if heard {
        Ok(())
    } else {
        Err(Failure::last_os("window.attach"))
    }
}

unsafe extern "system" fn on_window(
    window: HWND,
    id: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    number: usize,
    _data: usize,
) -> LRESULT {
    if id == WM_NCDESTROY {
        // SAFETY: the one that `hear` put there.
        unsafe { RemoveWindowSubclass(window, Some(on_window), number) };
    }
    let message = Message {
        window,
        id,
        wparam,
        lparam,
    };
    if let Some(answer) = with(|window| before(window, &message)).flatten() {
        return answer;
    }
    let answer = message.pass_on();
    if is_a_change(id) {
        with(|window| after(window, id));
    }
    answer
}

unsafe extern "system" fn on_view(
    view: HWND,
    id: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    number: usize,
    _data: usize,
) -> LRESULT {
    if id == WM_NCDESTROY {
        // SAFETY: the one that `hear` put there.
        unsafe { RemoveWindowSubclass(view, Some(on_view), number) };
    }
    let message = Message {
        window: view,
        id,
        wparam,
        lparam,
    };
    if let Some(answer) = with(|window| of_view(&window.system, &message)).flatten() {
        return answer;
    }
    let answer = message.pass_on();
    if id == WM_SETFOCUS {
        with(Window::look_again);
    }
    answer
}

fn of_view(native: &Native, message: &Message) -> Option<LRESULT> {
    match message.id {
        WM_NCHITTEST => {
            let hit = frame::hit(native, frame::point_of(message.lparam))?;
            (hit != HTCLIENT).then_some(HTTRANSPARENT as LRESULT)
        }
        WM_WINDOWPOSCHANGING => {
            // SAFETY: Windows passes this structure with this message, and it may be
            // changed.
            let wanted = unsafe { (message.lparam as *mut WINDOWPOS).as_mut() }?;
            frame::make_room(native, wanted);
            None
        }
        // Flutter keeps the keys, and the menu of the window never came.
        WM_SYSKEYDOWN if message.wparam == SPACE => {
            menu::open(None);
            Some(0)
        }
        WM_SYSCHAR if message.wparam == SPACE => Some(0),
        _ => maximize::is_kept_from_the_view(native, message).then_some(0),
    }
}

fn before(window: &Window, message: &Message) -> Option<LRESULT> {
    let native = &window.system;
    if native.is_own.get()
        && let Some(answer) =
            maximize::window(native, message).or_else(|| of_own_frame(native, message))
    {
        return Some(answer);
    }
    match message.id {
        WM_ERASEBKGND => {
            frame::paint(native, message.wparam as _);
            Some(1)
        }
        WM_GETMINMAXINFO => {
            let answer = message.pass_on();
            // SAFETY: Windows passes this structure with this message, to be filled in.
            let sizes = unsafe { (message.lparam as *mut MINMAXINFO).as_mut() }?;
            let units = native.units();
            sizes.ptMinTrackSize.x = (SMALLEST.width * units).round() as i32;
            sizes.ptMinTrackSize.y = (SMALLEST.height * units).round() as i32;
            Some(answer)
        }
        WM_SYSCOMMAND
            if message.wparam & 0xfff0 == SC_KEYMENU as usize
                && message.lparam == SPACE as LPARAM =>
        {
            menu::open(None);
            Some(0)
        }
        // Whoever shows it, one that is disabled would take no press at all.
        WM_SHOWWINDOW if message.wparam != 0 => {
            native.can_be_used(true);
            None
        }
        WM_ENTERSIZEMOVE => {
            native.is_held.set(true);
            None
        }
        WM_EXITSIZEMOVE => {
            native.is_held.set(false);
            window.let_go();
            None
        }
        WM_CLOSE => {
            // An installer sends one more after it has already asked to leave.
            if !native.session.is_closing() {
                window.close_asked();
            }
            Some(0)
        }
        WM_QUERYENDSESSION => Some(session::asked(native, message.lparam)),
        WM_ENDSESSION => {
            session::ends(native, message.wparam != 0, message.lparam);
            Some(0)
        }
        WM_WTSSESSION_CHANGE => {
            let (cause, is_so) = match u32::try_from(message.wparam).ok()? {
                WTS_SESSION_LOCK => (Dark::Locked, true),
                WTS_SESSION_UNLOCK => (Dark::Locked, false),
                WTS_CONSOLE_DISCONNECT | WTS_REMOTE_DISCONNECT => (Dark::OtherUser, true),
                WTS_CONSOLE_CONNECT | WTS_REMOTE_CONNECT => (Dark::OtherUser, false),
                _ => return None,
            };
            window.darken(cause, is_so);
            None
        }
        WM_POWERBROADCAST if message.wparam == PBT_POWERSETTINGCHANGE as usize => {
            // SAFETY: with this value Windows passes this structure.
            let setting = unsafe { (message.lparam as *const POWERBROADCAST_SETTING).as_ref() }?;
            let is_display = {
                let (one, other) = (&setting.PowerSetting, &GUID_SESSION_DISPLAY_STATUS);
                (one.data1, one.data2, one.data3, one.data4)
                    == (other.data1, other.data2, other.data3, other.data4)
            };
            if is_display {
                window.darken(Dark::Asleep, setting.Data[0] == 0);
            }
            None
        }
        _ => None,
    }
}

fn of_own_frame(native: &Native, message: &Message) -> Option<LRESULT> {
    match message.id {
        WM_NCCALCSIZE if message.wparam != 0 => {
            // SAFETY: with this value Windows passes this structure, to be changed. It
            // is not borrowed while the message goes on to the others.
            let top = unsafe { (message.lparam as *const NCCALCSIZE_PARAMS).as_ref() }?.rgrc[0].top;
            let answer = message.pass_on();
            // SAFETY: as above.
            let sizes = unsafe { (message.lparam as *mut NCCALCSIZE_PARAMS).as_mut() }?;
            frame::give_back_the_top(native, sizes, top);
            Some(answer)
        }
        WM_NCHITTEST => {
            frame::hit(native, frame::point_of(message.lparam)).map(|hit| hit as LRESULT)
        }
        // Without the last argument Windows paints the title bar it used to have.
        WM_NCACTIVATE => Some(
            Message {
                lparam: -1,
                ..*message
            }
            .pass_on(),
        ),
        WM_NCLBUTTONDOWN if message.wparam == HTCAPTION as usize => {
            keep_drawing(native);
            None
        }
        WM_NCRBUTTONUP if message.wparam == HTCAPTION as usize => {
            menu::open(Some(frame::point_of(message.lparam)));
            Some(0)
        }
        _ => None,
    }
}

/// Windows waits half a second for the mouse to move after a press on a title bar, and
/// the interface stands still meanwhile.
fn keep_drawing(native: &Native) {
    let mut at = Default::default();
    // SAFETY: see `Native`; the structure outlives the call, and the message carries
    // nothing but numbers.
    unsafe {
        GetCursorPos(&mut at);
        let at = (at.y as u16 as LPARAM) << 16 | at.x as u16 as LPARAM;
        PostMessageW(native.window, WM_MOUSEMOVE, 0, at);
    }
}

fn is_a_change(id: u32) -> bool {
    matches!(
        id,
        WM_ACTIVATE
            | WM_NCACTIVATE
            | WM_DISPLAYCHANGE
            | WM_DPICHANGED
            | WM_DWMCOLORIZATIONCOLORCHANGED
            | WM_DWMCOMPOSITIONCHANGED
            | WM_SHOWWINDOW
            | WM_WINDOWPOSCHANGED
    )
}

fn after(window: &Window, id: u32) {
    match id {
        WM_DPICHANGED | WM_DWMCOMPOSITIONCHANGED => frame::apply(&window.system),
        // The runner has just put the theme of Windows there.
        WM_DWMCOLORIZATIONCOLORCHANGED => frame::apply_dark(&window.system),
        _ => {}
    }
    window.look_again();
}
