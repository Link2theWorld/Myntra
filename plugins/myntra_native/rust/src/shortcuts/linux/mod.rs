//! On X11 a program takes its hotkeys itself. On Wayland the desktop has them, and the
//! user is the one who says which keys they are.

mod layout;
mod portal;
mod session;
mod x11;

use crate::api::shortcuts::{KeyLabel, Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::{Failure, background};

pub use session::take_activation_token;

/// A desktop on Wayland has an X11 screen for older programs, where a hotkey could be
/// taken and then only worked while one of those is in front.
fn is_wayland() -> bool {
    let is = |name, value: &str| std::env::var_os(name).is_some_and(|found| found == value);
    is("XDG_SESSION_TYPE", "wayland")
        || std::env::var_os("WAYLAND_DISPLAY").is_some_and(|name| !name.is_empty())
}

pub async fn apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    if is_wayland() {
        return portal::apply(wanted).await;
    }
    background::blocking(move || Ok(x11::apply(wanted))).await
}

pub async fn check(candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    if is_wayland() {
        return Ok(None);
    }
    background::blocking(move || Ok(x11::check(&candidate))).await
}

pub async fn key_labels() -> Result<Vec<KeyLabel>, Failure> {
    let group = if is_wayland() {
        0
    } else {
        background::blocking(|| Ok(x11::group())).await?
    };
    layout::labels(group).await
}

fn refused(wanted: &[Shortcut], problem: ShortcutProblem) -> Vec<ShortcutResult> {
    wanted
        .iter()
        .map(|shortcut| ShortcutResult {
            id: shortcut.id.clone(),
            problem: Some(problem),
            os_code: None,
            shown_as: None,
        })
        .collect()
}
