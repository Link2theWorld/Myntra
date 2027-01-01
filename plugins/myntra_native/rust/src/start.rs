use std::sync::atomic::{AtomicBool, Ordering};

use crate::api::common::Identity;
use crate::base::{Failure, edition, journal};

/// Set while developing. Nothing that outlives the program is written then, so a
/// Myntra the developer has installed keeps its own.
static SAFE_MODE: AtomicBool = AtomicBool::new(false);

/// A hot restart starts again, in the same edition.
pub fn start(edition: &str, safe_mode: bool) -> Result<Identity, Failure> {
    journal::install();
    let identity = edition::choose(edition)?.identity()?;
    SAFE_MODE.store(safe_mode, Ordering::SeqCst);
    Ok(identity)
}

pub fn is_safe_mode() -> bool {
    SAFE_MODE.load(Ordering::SeqCst)
}
