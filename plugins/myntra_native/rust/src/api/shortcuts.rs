use flutter_rust_bridge::frb;

use super::common::{Failure, Runs};
use crate::frb_generated::StreamSink;
use crate::{shortcuts, start};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum ShortcutModifier {
    Control,
    Alt,
    Shift,
    Meta,
}

/// `usb_key` is the place on the keyboard: USB HID page × 65536 + id.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Shortcut {
    pub id: String,
    pub usb_key: u32,
    pub modifiers: Vec<ShortcutModifier>,
    pub description: String,
    pub runs: Runs,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShortcutProblem {
    TakenByApp,
    TakenBySystem,
    KeyNotUsable,
    NeedsModifier,
    DesktopUnsupported,
    NeedsConsent,
    Other,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ShortcutResult {
    pub id: String,
    pub problem: Option<ShortcutProblem>,
    pub os_code: Option<i32>,
    pub shown_as: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KeyLabel {
    pub usb_key: u32,
    pub label: String,
}

#[frb(sync)]
pub fn shortcut_presses(sink: StreamSink<String>) {
    shortcuts::listen(move |id| sink.add(id).is_ok());
}

pub async fn shortcuts_apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    if start::is_safe_mode() {
        return Ok(wanted.into_iter().map(unsupported).collect());
    }
    shortcuts::apply(wanted).await
}

pub async fn shortcut_check(candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    shortcuts::check(candidate).await
}

pub async fn shortcut_key_labels() -> Result<Vec<KeyLabel>, Failure> {
    shortcuts::key_labels().await
}

fn unsupported(shortcut: Shortcut) -> ShortcutResult {
    ShortcutResult {
        id: shortcut.id,
        problem: Some(ShortcutProblem::DesktopUnsupported),
        os_code: None,
        shown_as: None,
    }
}
