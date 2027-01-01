use crate::api::common::{Failure, unfinished};
use crate::api::shortcuts::{KeyLabel, Shortcut, ShortcutProblem, ShortcutResult};

const UNFINISHED: &str = "shortcuts.unfinished";

pub fn listen(_sink: impl Fn(String) -> bool + Send + 'static) {}

pub async fn apply(_wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    unfinished(UNFINISHED)
}

pub async fn check(_candidate: Shortcut) -> Result<Option<ShortcutProblem>, Failure> {
    unfinished(UNFINISHED)
}

pub async fn key_labels() -> Result<Vec<KeyLabel>, Failure> {
    unfinished(UNFINISHED)
}
