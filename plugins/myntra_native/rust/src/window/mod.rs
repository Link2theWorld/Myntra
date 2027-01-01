#[cfg(windows)]
#[allow(dead_code)]
mod session;

use std::ffi::c_void;

use crate::api::common::{Failure, unfinished};
use crate::api::window::{
    DisplayInfo, Placement, TitleBar, WindowEvent, WindowLook, WindowOpening, WindowSetup,
};

const UNFINISHED: &str = "window.unfinished";

/// The runner has made the window and the view in it, and has shown neither. Both
/// are what the system calls them: `NSWindow` and `NSView`, `HWND`, `GtkWindow` and
/// `GtkWidget`. Runs on the main thread.
pub fn attach(_window: *mut c_void, _view: *mut c_void) -> Result<(), Failure> {
    Ok(())
}

/// A Mac only: Cmd+Q, the Dock, or the end of the session, by its `kAEQuitReason`.
/// True when the answer comes later.
pub fn quit_asked(_reason: i32) -> bool {
    false
}

/// For `wiring`, from any thread, and without an open window nothing at all.
pub fn bring_to_front() {}

/// For `wiring`, as above.
pub fn toggle_from_outside() {}

/// For `wiring`: the window is hidden and nothing is left to bring it back with.
pub fn surface_minimized() {}

/// For `wiring`, when another block noticed the computer wake up.
pub fn woke() {}

pub fn listen(_sink: impl Fn(WindowEvent) -> bool + Send + 'static) {}

pub async fn open(_setup: WindowSetup) -> Result<WindowOpening, Failure> {
    unfinished(UNFINISHED)
}

pub async fn show() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn hide() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn toggle() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn minimize() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn toggle_maximized() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn leave_full_screen() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn set_pinned(_pinned: bool) -> Result<bool, Failure> {
    unfinished(UNFINISHED)
}

pub fn set_look(_look: WindowLook) {}

pub fn set_title_bar(_bar: TitleBar) {}

pub fn answer_quit(_ticket: u32, _leave: bool) {}

pub async fn placement_now() -> Result<Option<Placement>, Failure> {
    unfinished(UNFINISHED)
}

pub async fn displays() -> Result<Vec<DisplayInfo>, Failure> {
    unfinished(UNFINISHED)
}
