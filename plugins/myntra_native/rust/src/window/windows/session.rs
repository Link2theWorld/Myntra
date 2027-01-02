//! Windows may end the process as soon as `WM_ENDSESSION` returns, so the
//! window procedure keeps the thread's messages, and with them the engine and
//! Dart, running until Dart reports the preferences written.

use std::cell::Cell;
use std::ptr::{null, null_mut};
use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::{LPARAM, LRESULT};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, ENDSESSION_CLOSEAPP, MSG, MWMO_INPUTAVAILABLE, MsgWaitForMultipleObjectsEx,
    PM_REMOVE, PeekMessageW, PostQuitMessage, QS_ALLINPUT, TranslateMessage, WM_QUIT,
};

use crate::api::window::QuitReason;
use crate::window::{ask_to_quit, forget_to_quit, is_ready, is_waiting_to_quit};
use crate::wiring::{Farewell, Signal, raise};

use super::Native;

#[derive(Default)]
pub struct Session {
    ticket: Cell<Option<u32>>,
    is_closing: Cell<bool>,
}

impl Session {
    /// An installer has asked the app to leave, and waits for that.
    pub fn is_closing(&self) -> bool {
        self.is_closing.get()
    }

    /// Saves, and no more: the user may still call it off.
    fn save(&self) {
        if is_ready() && self.ticket.get().is_none() {
            self.ticket.set(ask_to_quit(QuitReason::Session));
        }
    }
}

/// `WM_QUERYENDSESSION`. Myntra never holds up the end of a session.
pub fn asked(native: &Native, lparam: LPARAM) -> LRESULT {
    if !closes_the_app_alone(lparam) {
        native.session.save();
    }
    1
}

/// `WM_ENDSESSION`, which comes with `is_over` false when somebody else held it up.
pub fn ends(native: &Native, is_over: bool, lparam: LPARAM) {
    let session = &native.session;
    if !is_over {
        session.ticket.take().into_iter().for_each(forget_to_quit);
    } else if closes_the_app_alone(lparam) {
        session.is_closing.set(true);
        if is_ready() {
            ask_to_quit(QuitReason::Installer);
        } else {
            crate::window::with(|window| window.end());
        }
    } else {
        session.save();
        raise(Signal::Leaving(Some(Farewell::Quit)));
        let is_saved = || {
            session
                .ticket
                .get()
                .is_none_or(|ticket| !is_waiting_to_quit(ticket))
        };
        if !wait_while_pumping(BUDGET, is_saved, pump_messages) {
            log::warn!("the session ends before the settings are saved");
        }
    }
}

/// Well inside the time Windows waits before it lists the app as holding up
/// the shutdown.
const BUDGET: Duration = Duration::from_secs(2);

/// An installer has Windows close the app whose files it replaces, and waits
/// for the process to end. The session goes on.
fn closes_the_app_alone(lparam: isize) -> bool {
    lparam as u32 & ENDSESSION_CLOSEAPP != 0
}

fn wait_while_pumping(
    budget: Duration,
    mut done: impl FnMut() -> bool,
    mut pump: impl FnMut(Duration) -> bool,
) -> bool {
    let deadline = Instant::now() + budget;
    loop {
        if done() {
            return true;
        }
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() || !pump(left) {
            return done();
        }
    }
}

/// False once `WM_QUIT` arrives, which goes back for the outer loop.
fn pump_messages(timeout: Duration) -> bool {
    let millis = u32::try_from(timeout.as_millis()).unwrap_or(u32::MAX - 1);
    // SAFETY: the structure outlives the calls, and there are no handles to wait for.
    unsafe {
        MsgWaitForMultipleObjectsEx(0, null(), millis, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        let mut message: MSG = std::mem::zeroed();
        while PeekMessageW(&mut message, null_mut(), 0, 0, PM_REMOVE) != 0 {
            if message.message == WM_QUIT {
                PostQuitMessage(message.wParam as i32);
                return false;
            }
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;
    use windows_sys::Win32::UI::WindowsAndMessaging::ENDSESSION_LOGOFF;

    #[test]
    fn only_an_installer_closes_the_app_alone() {
        assert!(closes_the_app_alone(ENDSESSION_CLOSEAPP as isize));
        assert!(!closes_the_app_alone(0));
        // A log off sets the top bit, which a 32-bit value extends.
        assert!(!closes_the_app_alone(ENDSESSION_LOGOFF as i32 as isize));
    }

    #[test]
    fn a_save_already_reported_returns_without_pumping() {
        let pumps = Cell::new(0);

        let saved = wait_while_pumping(
            BUDGET,
            || true,
            |_| {
                pumps.set(pumps.get() + 1);
                true
            },
        );

        assert!(saved);
        assert_eq!(pumps.get(), 0);
    }

    #[test]
    fn pumping_stops_once_the_save_is_reported() {
        let pumps = Cell::new(0);

        let saved = wait_while_pumping(
            BUDGET,
            || pumps.get() == 3,
            |_| {
                pumps.set(pumps.get() + 1);
                true
            },
        );

        assert!(saved);
        assert_eq!(pumps.get(), 3);
    }

    #[test]
    fn a_save_never_reported_gives_up_after_the_budget() {
        let budget = Duration::from_millis(40);
        let longest = Cell::new(Duration::ZERO);
        let started = Instant::now();

        let saved = wait_while_pumping(
            budget,
            || false,
            |left| {
                longest.set(longest.get().max(left));
                std::thread::sleep(left.min(Duration::from_millis(5)));
                true
            },
        );

        assert!(!saved);
        assert!(started.elapsed() >= budget);
        assert!(longest.get() <= budget);
    }

    #[test]
    fn a_quit_message_ends_the_wait() {
        let pumps = Cell::new(0);

        let saved = wait_while_pumping(
            BUDGET,
            || false,
            |_| {
                pumps.set(pumps.get() + 1);
                false
            },
        );

        assert!(!saved);
        assert_eq!(pumps.get(), 1);
    }
}
