//! How Myntra is started: once at a time, at login, by a link, and what of that the
//! system keeps.

mod autostart;
mod links;

#[cfg(any(not(target_os = "macos"), test))]
mod start;

#[cfg(any(windows, test))]
mod command;
#[cfg(any(target_os = "linux", test))]
mod desktop_file;

#[cfg(target_os = "linux")]
#[path = "linux/mod.rs"]
mod native;
#[cfg(target_os = "macos")]
#[path = "macos/mod.rs"]
mod native;
#[cfg(windows)]
#[path = "windows/mod.rs"]
mod native;

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Instant;

use crate::api::common::{Failure, FailureKind};
use crate::api::launch::{AutostartStatus, AutostartWish, IncomingLink};
use crate::base::{background, edition, journal};
use crate::wiring::{Signal, raise};

use autostart::Step;
use links::{Book, Refusal, Taken};
#[cfg(not(target_os = "macos"))]
use start::Start;

/// In place of a link, for an interface that will listen to none any more.
const NO_MORE: u32 = 0;

static LINKS: Mutex<Book> = Mutex::new(Book::new());
static AT_LOGIN: AtomicBool = AtomicBool::new(false);

/// What reads and writes the entry for the login takes its turn, so that the last
/// wish is the one that stays.
static ENTRY: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn links() -> MutexGuard<'static, Book> {
    LINKS.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Before the application has finished launching, on a Mac only.
pub fn app_will_launch() {
    #[cfg(target_os = "macos")]
    native::will_launch();
}

/// Windows, before there is a window: true when another Myntra is running and has
/// taken over what this one was started with, so this one has to leave.
#[cfg(windows)]
pub fn claim() -> bool {
    let arguments = std::env::args_os().skip(1);
    let start = Start::of(arguments.map(|argument| argument.to_string_lossy().into_owned()));
    let is_second = native::hands_over(&start);
    if !is_second {
        started(&start);
    }
    is_second
}

#[cfg(not(windows))]
pub fn claim() -> bool {
    false
}

/// Linux: the command line of this start or of a later one, and what lets the
/// window come to the front.
#[cfg(target_os = "linux")]
pub fn deliver(arguments: Vec<String>, activation: Option<String>) {
    static IS_RUNNING: AtomicBool = AtomicBool::new(false);
    let start = Start::of(arguments);
    if !IS_RUNNING.swap(true, Ordering::SeqCst) {
        started(&start);
        return;
    }
    if let Some(activation) = activation {
        crate::wiring::activate(activation);
    }
    started_again(&start);
}

#[cfg(not(target_os = "linux"))]
pub fn deliver(_arguments: Vec<String>, _activation: Option<String>) {}

/// The start of this very program.
#[cfg(not(target_os = "macos"))]
fn started(start: &Start) {
    AT_LOGIN.store(start.at_login, Ordering::SeqCst);
    came(&start.links);
}

/// Another start, which left it to this one.
#[cfg(not(target_os = "macos"))]
fn started_again(start: &Start) {
    if !came(&start.links) && !start.at_login {
        raise(Signal::StartedAgain);
    }
}

/// True when the links say what is to happen, and somebody who only started the
/// program needs no answer.
fn came<Link: AsRef<str>>(links: &[Link]) -> bool {
    let schemes = edition::chosen().map_or(&[][..], |edition| edition.schemes);
    let mut is_settled = false;
    for link in links {
        let link = link.as_ref();
        // All under one lock, or a listener that comes in between gets it twice.
        let mut book = self::links();
        match book.take(link, schemes, Instant::now()) {
            Taken::Waiting(id) => {
                log::info!("a link came in: {}", journal::link_for_log(link));
                raise(Signal::LinkArrived);
                book.hand_on(id);
                is_settled = true;
            }
            Taken::Repeated => is_settled = true,
            Taken::Refused(Refusal::NotOurs) => log::info!("a link of somebody else was dropped"),
            Taken::Refused(refusal) => log::warn!(
                "a link was dropped, {refusal:?}: {}",
                journal::link_for_log(link)
            ),
        }
    }
    is_settled
}

pub fn started_at_login() -> bool {
    AT_LOGIN.load(Ordering::SeqCst)
}

pub fn listen(sink: impl Fn(IncomingLink) -> bool + Send + 'static) {
    links().listen(Box::new(sink));
}

pub fn accept(id: u32) {
    if id == NO_MORE {
        links().leave();
    } else {
        links().accept(id);
    }
}

pub async fn read_autostart() -> Result<AutostartStatus, Failure> {
    let _turn = ENTRY.lock().await;
    background::blocking(|| native::entry().map(AutostartStatus::from)).await
}

pub async fn reconcile_autostart(wish: AutostartWish) -> Result<AutostartStatus, Failure> {
    let _turn = ENTRY.lock().await;
    background::blocking(move || {
        let entry = native::entry()?;
        match autostart::at_start(&wish, entry) {
            Step::Leave => Ok(entry.into()),
            Step::Write(enabled) => write(enabled),
        }
    })
    .await
}

pub async fn write_autostart(enabled: bool) -> Result<AutostartStatus, Failure> {
    let _turn = ENTRY.lock().await;
    background::blocking(move || write(enabled)).await
}

/// What counts is what the system says afterwards.
fn write(enabled: bool) -> Result<AutostartStatus, Failure> {
    let written = native::write_entry(enabled);
    let now = native::entry()?;
    match written {
        Err(failure) if !now.is(enabled) => Err(failure),
        _ => Ok(now.into()),
    }
}

pub async fn open_autostart_settings() -> Result<(), Failure> {
    native::open_autostart_settings().await
}

pub async fn register_schemes() -> Result<Vec<String>, Failure> {
    background::blocking(native::register_schemes).await
}

/// For the uninstaller: zero once nothing starts this program any more.
#[cfg(windows)]
pub fn forget() -> i32 {
    match native::forget() {
        Ok(()) => 0,
        Err(failure) => {
            log::error!("something still starts a program that goes: {failure}");
            1
        }
    }
}

/// Shows it in its folder, and selects it there.
pub async fn reveal(path: String) -> Result<(), Failure> {
    let is_there = {
        let path = path.clone();
        background::blocking(move || {
            Ok(Path::new(&path).is_absolute() && Path::new(&path).symlink_metadata().is_ok())
        })
        .await?
    };
    if !is_there {
        return Err(Failure::new(FailureKind::Invalid, "launch.no-such-file"));
    }
    native::reveal(path).await
}

/// From what the computer has for all its users; only Windows keeps such numbers.
#[cfg(windows)]
pub async fn machine_dword(key: String, value: String) -> Option<u32> {
    native::machine_dword(&key, &value)
}

#[cfg(not(windows))]
pub async fn machine_dword(_key: String, _value: String) -> Option<u32> {
    None
}
