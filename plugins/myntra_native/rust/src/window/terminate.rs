//! `SIGTERM`, which ends the program only after it has put everything back.

use std::ffi::c_int;
use std::os::fd::{FromRawFd, IntoRawFd, OwnedFd};
use std::sync::atomic::{AtomicI32, Ordering};
use std::time::Duration;

use tokio::io::AsyncReadExt;
use tokio::net::unix::pipe::Receiver;

use crate::api::window::QuitReason;
use crate::base::{Failure, background, main_thread};

/// How long the program may take to answer. The interface has a shorter limit of its
/// own, so this only ends one where nobody is left to answer.
const LAST_RESORT: Duration = Duration::from_secs(15);

static WAY_OUT: AtomicI32 = AtomicI32::new(-1);

/// From the moment there is somebody to ask. Until then the signal ends the program
/// as it always does.
pub fn watch() {
    if WAY_OUT.load(Ordering::SeqCst) >= 0 {
        return;
    }
    if let Err(failure) = start() {
        log::warn!("the program ends at once when it is told to: {failure}");
    }
}

fn start() -> Result<(), Failure> {
    let (way_in, way_out) = pipe()?;
    WAY_OUT.store(way_out.into_raw_fd(), Ordering::SeqCst);
    // SAFETY: every field of the structure may be zero, and the handler only calls
    // what may be called from one.
    let installed = unsafe {
        let mut action: libc::sigaction = std::mem::zeroed();
        action.sa_sigaction = note as extern "C" fn(c_int) as libc::sighandler_t;
        action.sa_flags = libc::SA_RESTART;
        libc::sigemptyset(&mut action.sa_mask);
        libc::sigaction(libc::SIGTERM, &action, std::ptr::null_mut())
    };
    if installed != 0 {
        return Err(Failure::last_os("window.signal"));
    }
    background::spawn(async move {
        let Ok(mut signals) = Receiver::from_owned_fd(way_in) else {
            return;
        };
        while signals.read_u8().await.is_ok() {
            let _ = main_thread::post(main_thread::When::Promptly, || {
                ask();
            });
        }
    });
    Ok(())
}

fn ask() {
    let Some(ticket) = super::ask_to_quit(QuitReason::Signal) else {
        return;
    };
    background::spawn(async move {
        tokio::time::sleep(LAST_RESORT).await;
        if super::is_waiting_to_quit(ticket) {
            log::error!("nobody answered the request to end");
            std::process::exit(1);
        }
    });
}

fn pipe() -> Result<(OwnedFd, OwnedFd), Failure> {
    let mut ends = [-1; 2];
    // SAFETY: room for both ends, and the flags are for descriptors just made here,
    // which nobody else owns.
    unsafe {
        if libc::pipe(ends.as_mut_ptr()) != 0 {
            return Err(Failure::last_os("window.signal"));
        }
        for end in ends {
            libc::fcntl(end, libc::F_SETFD, libc::FD_CLOEXEC);
            libc::fcntl(end, libc::F_SETFL, libc::O_NONBLOCK);
        }
        Ok((OwnedFd::from_raw_fd(ends[0]), OwnedFd::from_raw_fd(ends[1])))
    }
}

extern "C" fn note(_signal: c_int) {
    // SAFETY: `write` may be called from a signal handler. The pipe is never closed,
    // and a full one already says what there is to say.
    unsafe {
        libc::write(WAY_OUT.load(Ordering::SeqCst), c"t".as_ptr().cast(), 1);
    }
}
