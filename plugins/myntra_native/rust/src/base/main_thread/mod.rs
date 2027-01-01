//! The thread the window and the interface live on. Work for it becomes a task of
//! its own in the thread's event loop: it never runs inside the call that asked for
//! it, so a call into Dart is never interrupted by another one.

#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod system;
#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod system;
#[cfg(windows)]
#[path = "windows.rs"]
mod system;

use std::sync::OnceLock;
use std::thread::ThreadId;

use super::{Failure, FailureKind};

type Work = Box<dyn FnOnce() + Send>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum When {
    /// Waits out a loop the system has nested inside a drag, a resize or a menu.
    /// Everything that touches the window goes here.
    Settled,
    /// Also while a menu is open. Only for what the menu itself needs.
    Promptly,
}

static MAIN: OnceLock<ThreadId> = OnceLock::new();

/// The runner calls in on this thread before anything else does.
pub fn claim() -> Result<(), Failure> {
    MAIN.get_or_init(|| std::thread::current().id());
    if is_main() {
        system::prepare()
    } else {
        Err(Failure::new(FailureKind::Invalid, "main.second-thread"))
    }
}

pub fn is_main() -> bool {
    MAIN.get() == Some(&std::thread::current().id())
}

pub fn post(when: When, work: impl FnOnce() + Send + 'static) -> Result<(), Failure> {
    if MAIN.get().is_none() {
        return Err(Failure::new(FailureKind::NotReady, "main.not-claimed"));
    }
    system::post(when, Box::new(work))
}

/// The system calls in from C here, and a panic may not go back out to it.
fn guarded(work: Work) {
    if std::panic::catch_unwind(std::panic::AssertUnwindSafe(work)).is_err() {
        log::error!("work on the main thread panicked");
    }
}

/// Comes back with `main.gone` when the event loop ends before the work's turn.
pub async fn call<T: Send + 'static>(
    when: When,
    work: impl FnOnce() -> Result<T, Failure> + Send + 'static,
) -> Result<T, Failure> {
    let (done, result) = tokio::sync::oneshot::channel();
    post(when, move || {
        let _ = done.send(work());
    })?;
    result
        .await
        .unwrap_or_else(|_| Err(Failure::closed("main.gone")))
}
