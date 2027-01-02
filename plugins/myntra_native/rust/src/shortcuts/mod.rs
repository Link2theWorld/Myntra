//! Hotkeys that work wherever the user is.

mod keys;
mod rules;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
use linux as system;
#[cfg(target_os = "macos")]
use macos as system;
#[cfg(windows)]
use windows as system;

/// For the window, which on Wayland needs one to come to the front after a press.
#[cfg(target_os = "linux")]
pub use linux::take_activation_token;

use crate::api::common::{Failure, Runs};
use crate::api::shortcuts::{KeyLabel, Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::{Outlet, Unheard};
use crate::wiring::{Signal, raise};

/// A press that nobody hears is over by the time anybody listens.
static PRESSES: Outlet<String> = Outlet::new(Unheard::Dropped);

pub fn listen(sink: impl Fn(String) -> bool + Send + 'static) {
    PRESSES.listen([], sink);
}

fn pressed((id, runs): (String, Runs)) {
    raise(Signal::Chosen(runs));
    PRESSES.emit(id);
}

pub async fn apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    system::apply(wanted).await
}

pub async fn check(candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    system::check(candidate).await
}

pub async fn key_labels() -> Result<Vec<KeyLabel>, Failure> {
    system::key_labels().await
}
