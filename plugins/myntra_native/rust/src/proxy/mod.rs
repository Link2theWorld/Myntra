//! The proxy settings of the system. The interface says what it wants, and the rules in
//! `keeper` see to it that nothing is lost on the way and nothing gets out.

pub mod bypass;
mod computer;
pub mod keeper;
pub mod layout;
pub mod patient;
pub mod process;
pub mod record;
pub mod system;
pub mod watch;
pub mod words;

#[cfg(target_os = "linux")]
pub mod linux;
#[cfg(target_os = "macos")]
pub mod macos;
#[cfg(unix)]
mod tool;
#[cfg(unix)]
mod unix;
#[cfg(windows)]
pub mod windows;

#[cfg(target_os = "linux")]
use linux as here;
#[cfg(target_os = "macos")]
use macos as here;
#[cfg(windows)]
use windows as here;

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use computer::Computer;
use keeper::{Keeper, nothing};
use patient::Patient;
use process::Process;
use record::Folder;

use crate::api::proxy::{ProxyHold, ProxyNotice, ProxyReport, ProxySkip, ProxyWish};
use crate::base::{Failure, FailureKind, Outlet, Unheard, background, edition};
use crate::wiring::Farewell;

const WATCH: &str = "--watch-system-proxy";
/// In place of the process, for an installer that is about to replace the program.
const STOP: &str = "stop";
/// Tells Myntra that the watcher has opened it again.
const AFTER_CRASH: &str = "--after-crash";

/// Putting everything back may take this long.
const LIMIT: Duration = Duration::from_secs(2);
/// A change comes as several messages in a row.
const SETTLED: Duration = Duration::from_millis(40);

type Engine = Keeper<Patient<here::Here>, Folder, Computer>;

/// Only while there is something to look after.
struct Held {
    engine: Engine,
    _changes: Option<here::Changes>,
    _ending: Option<here::Ending>,
}

struct Leaving {
    farewell: Option<Farewell>,
    /// As the record has it.
    told: Option<Farewell>,
}

static HELD: Mutex<Option<Held>> = Mutex::new(None);
/// First come, first served.
static TURN: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
static LAST_WISH: AtomicU64 = AtomicU64::new(0);
static LEAVING: Mutex<Leaving> = Mutex::new(Leaving {
    farewell: None,
    told: None,
});
static NOTICES: Outlet<ProxyNotice> = Outlet::new(Unheard::Dropped);

/// For an installer: zero once no proxy of ours is left behind.
pub fn clear_stale() -> i32 {
    let passed_on = pass_on();
    if let Ok(Some(code)) = passed_on {
        return code;
    }
    let port = second_argument().and_then(|port| port.parse().ok());
    let cleared = new_engine()
        .and_then(|mut engine| engine.clear_everything(port.unwrap_or(keeper::USUAL_PORT)));
    match cleared {
        Ok(report) => {
            // What somebody else has changed since is theirs.
            let is_left = |skip: &ProxySkip| skip.reason != FailureKind::Busy;
            i32::from(passed_on.is_err() || report.skipped.iter().any(is_left))
        }
        Err(failure) => {
            log::error!("the proxy settings cannot be cleared: {failure}");
            1
        }
    }
}

/// `--watch-system-proxy`: stays until the Myntra that started it is gone, and then
/// opens it again, or finishes putting the proxy settings back.
pub fn watch() -> i32 {
    let asked = second_argument().unwrap_or_default();
    let (Ok(edition), Ok(mut engine)) = (edition::chosen(), new_engine()) else {
        return 1;
    };
    if asked == STOP {
        return match pass_on() {
            Ok(Some(code)) => code,
            _ => i32::from(engine.stand_down().is_err()),
        };
    }
    let Ok(process) = asked.parse::<Process>() else {
        return 1;
    };
    let mut stage = watch::Here {
        title: edition.display_name,
    };
    watch::watch(&mut engine, &mut stage, process)
}

/// An installer may run as an administrator with an account of its own, and then all this
/// is about whoever has the desktop: gives the exit code when they have done it.
fn pass_on() -> Result<Option<i32>, Failure> {
    #[cfg(windows)]
    if let Some(user) = windows::whose_desktop_is_it()? {
        let arguments: Vec<_> = std::env::args().skip(1).collect();
        let arguments: Vec<_> = arguments.iter().map(String::as_str).collect();
        let code = user.run(&arguments).inspect_err(|failure| {
            log::error!("the user of the desktop is out of reach: {failure}");
        });
        return code.map(Some);
    }
    Ok(None)
}

fn second_argument() -> Option<String> {
    std::env::args_os().nth(2)?.into_string().ok()
}

fn start_watcher(me: &Process) -> Result<Process, Failure> {
    let arguments = [WATCH, &me.to_string()];
    #[cfg(unix)]
    return unix::start_this(&arguments);
    #[cfg(windows)]
    return windows::open_again(&arguments);
}

fn new_engine() -> Result<Engine, Failure> {
    let folder = Folder::new(edition::chosen()?.data_dir()?);
    let system = Patient::<here::Here>::new(Default::default())?;
    Ok(Keeper::new(system, folder, Computer::new()?))
}

/// From `wiring`. Once Myntra is on its way out nothing may turn the proxy on again,
/// until the way out is called off. The watcher knows of it once anything that was asked
/// for after this is answered.
pub fn set_leaving(farewell: Option<Farewell>) {
    leaving().farewell = farewell;
    background::spawn(async {
        let _turn = TURN.lock().await;
        let told = background::blocking(|| {
            if let Some(held) = held().as_mut() {
                tell_the_watcher(&mut held.engine);
            }
            Ok(())
        });
        if let Err(failure) = told.await {
            log::error!("the watcher does not know that Myntra is leaving: {failure}");
        }
    });
}

fn leaving() -> MutexGuard<'static, Leaving> {
    LEAVING.lock().unwrap_or_else(PoisonError::into_inner)
}

fn tell_the_watcher(engine: &mut Engine) {
    let farewell = {
        let leaving = leaving();
        if leaving.told == leaving.farewell {
            return;
        }
        leaving.farewell
    };
    match engine.set_leaving(farewell) {
        Ok(()) => leaving().told = farewell,
        Err(failure) => {
            log::error!("the watcher does not know that Myntra is leaving: {failure}");
        }
    }
}

pub fn listen(sink: impl Fn(ProxyNotice) -> bool + Send + 'static) {
    NOTICES.listen([], sink);
}

pub async fn take_over(wish: ProxyWish) -> Result<ProxyReport, Failure> {
    let ticket = new_wish();
    let gives_way =
        move || leaving().farewell.is_some() || LAST_WISH.load(Ordering::SeqCst) != ticket;
    in_turn(move |engine| {
        if gives_way() {
            return Ok(nothing());
        }
        engine.take_over(wish.port, &wish.bypass, &gives_way)
    })
    .await
}

pub async fn restore() -> Result<ProxyReport, Failure> {
    let ticket = new_wish();
    in_turn(move |engine| {
        if LAST_WISH.load(Ordering::SeqCst) != ticket {
            return Ok(nothing());
        }
        engine.restore(LIMIT)
    })
    .await
}

pub async fn clear_leftovers(mixed_port: u16) -> Result<ProxyReport, Failure> {
    in_turn(move |engine| engine.clear_leftovers(mixed_port, LIMIT)).await
}

pub async fn inspect() -> Result<ProxyHold, Failure> {
    in_turn(Engine::inspect).await
}

/// Ends the watcher without putting anything back, when an installer takes over that
/// does not do so itself.
pub async fn stand_down() -> Result<(), Failure> {
    in_turn(Engine::stand_down).await
}

/// What was asked for before this is not wanted any more.
fn new_wish() -> u64 {
    LAST_WISH.fetch_add(1, Ordering::SeqCst) + 1
}

fn held() -> MutexGuard<'static, Option<Held>> {
    HELD.lock().unwrap_or_else(PoisonError::into_inner)
}

async fn in_turn<T: Send + 'static>(
    work: impl FnOnce(&mut Engine) -> Result<T, Failure> + Send + 'static,
) -> Result<T, Failure> {
    let _turn = TURN.lock().await;
    background::blocking(move || {
        with_engine(&mut held(), |engine| {
            tell_the_watcher(engine);
            work(engine)
        })
    })
    .await
}

/// Nothing of this stays in memory while the settings are not ours.
fn with_engine<T>(
    held: &mut Option<Held>,
    work: impl FnOnce(&mut Engine) -> Result<T, Failure>,
) -> Result<T, Failure> {
    let was_held = held.is_some();
    let (mut engine, changes, ending) = match held.take() {
        Some(held) => (held.engine, held._changes, held._ending),
        None => (new_engine()?, None, None),
    };
    let result = work(&mut engine);
    if engine.is_holding() {
        let unheard = |failure: &Failure| log::error!("the settings are not watched: {failure}");
        let (changes, ending) = if was_held {
            (changes, ending)
        } else {
            (
                here::Changes::listen(look_soon).inspect_err(unheard).ok(),
                here::Ending::listen(at_the_end).inspect_err(unheard).ok(),
            )
        };
        *held = Some(Held {
            engine,
            _changes: changes,
            _ending: ending,
        });
    }
    result
}

fn look_soon() {
    static IS_COMING: AtomicBool = AtomicBool::new(false);
    if IS_COMING.swap(true, Ordering::SeqCst) {
        return;
    }
    background::spawn(async {
        tokio::time::sleep(SETTLED).await;
        let _turn = TURN.lock().await;
        IS_COMING.store(false, Ordering::SeqCst);
        let looked = background::blocking(|| match &mut *held() {
            held @ Some(_) => with_engine(held, Engine::look_after),
            None => Ok(Vec::new()),
        });
        match looked.await {
            Ok(notices) => notices.into_iter().for_each(|notice| NOTICES.emit(notice)),
            Err(failure) => log::error!("nobody looked after the settings: {failure}"),
        }
    });
}

/// The system waits for this, and ends Myntra right after it.
fn at_the_end(farewell: Farewell) {
    leaving().farewell.get_or_insert(farewell);
    new_wish();
    let mut held = held();
    let Some(held) = held.as_mut() else { return };
    let done = match farewell {
        Farewell::Quit => held.engine.restore(Duration::from_secs(1)).map(drop),
        Farewell::Update => held.engine.stand_down(),
    };
    if let Err(failure) = done {
        log::error!("the end came too soon for the proxy settings: {failure}");
    }
}

#[cfg(test)]
mod trials;
