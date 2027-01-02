//! The button to maximize, which the interface draws and Windows has to know about to
//! offer its layouts there. The mouse over it goes to Windows, so the interface is told
//! of it by hand.

use std::cell::Cell;
use std::mem::size_of;

use windows_sys::Win32::Foundation::{LPARAM, LRESULT, POINT};
use windows_sys::Win32::Graphics::Gdi::ScreenToClient;
use windows_sys::Win32::UI::Controls::WM_MOUSELEAVE;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    TME_LEAVE, TME_NONCLIENT, TRACKMOUSEEVENT, TrackMouseEvent,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    HTMAXBUTTON, SendMessageW, WM_MOUSEMOVE, WM_NCLBUTTONDBLCLK, WM_NCLBUTTONDOWN, WM_NCLBUTTONUP,
    WM_NCMOUSELEAVE, WM_NCMOUSEMOVE,
};

use super::Native;
use super::frame::point_of;
use super::messages::Message;

#[derive(Default)]
pub struct Button {
    is_under: Cell<bool>,
    is_pressed: Cell<bool>,
    is_telling: Cell<bool>,
}

/// The answer to a message of the window that is about the button.
pub fn window(native: &Native, message: &Message) -> Option<LRESULT> {
    let button = &native.maximize;
    let is_on_it = message.wparam == HTMAXBUTTON as usize;
    match message.id {
        WM_NCMOUSEMOVE if is_on_it => enter(native, point_of(message.lparam)),
        WM_NCMOUSEMOVE | WM_NCMOUSELEAVE => leave(native),
        // Windows would draw a button of its own here.
        WM_NCLBUTTONDOWN | WM_NCLBUTTONDBLCLK if is_on_it => {
            button.is_pressed.set(true);
            return Some(0);
        }
        WM_NCLBUTTONUP if button.is_pressed.take() && is_on_it => {
            crate::window::tell(|window| {
                let _ = window.toggle_maximized();
            });
            return Some(0);
        }
        _ => {}
    }
    None
}

/// Whether the view may hear this message of its own.
pub fn is_kept_from_the_view(native: &Native, message: &Message) -> bool {
    let button = &native.maximize;
    if button.is_telling.get() {
        return false;
    }
    match message.id {
        // Windows sees that the mouse is not over the view and says so at once.
        WM_MOUSELEAVE => button.is_under.get(),
        WM_MOUSEMOVE => {
            button.is_under.set(false);
            false
        }
        _ => false,
    }
}

fn enter(native: &Native, mut at: POINT) {
    if !native.maximize.is_under.replace(true) {
        let mut request = TRACKMOUSEEVENT {
            cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
            dwFlags: TME_LEAVE | TME_NONCLIENT,
            hwndTrack: native.window,
            dwHoverTime: 0,
        };
        // SAFETY: see `Native`; the structure says its own size and outlives the call.
        unsafe { TrackMouseEvent(&mut request) };
    }
    // SAFETY: see `Native`; the structure outlives the call.
    unsafe { ScreenToClient(native.view, &mut at) };
    let at = (at.y as u16 as LPARAM) << 16 | at.x as u16 as LPARAM;
    tell_the_view(native, WM_MOUSEMOVE, at);
}

fn leave(native: &Native) {
    if native.maximize.is_under.take() {
        tell_the_view(native, WM_MOUSELEAVE, 0);
    }
}

fn tell_the_view(native: &Native, id: u32, lparam: LPARAM) {
    let telling = &native.maximize.is_telling;
    telling.set(true);
    // SAFETY: see `Native`; the message carries nothing but numbers.
    unsafe { SendMessageW(native.view, id, 0, lparam) };
    telling.set(false);
}
