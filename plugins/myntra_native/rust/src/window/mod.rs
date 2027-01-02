//! The main window. What it does is in `controller`, where it goes in `rules`, and
//! how each system does it in a file of its own.

mod controller;
mod quits;
mod rules;
mod system;

#[cfg(target_os = "linux")]
#[path = "linux/mod.rs"]
mod native;
#[cfg(target_os = "macos")]
#[path = "macos/mod.rs"]
mod native;
#[cfg(windows)]
#[path = "windows/mod.rs"]
mod native;
#[cfg(unix)]
mod terminate;

use std::cell::RefCell;
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use tokio::sync::watch;

use crate::api::common::{Failure, FailureKind};
use crate::api::window::{
    DisplayInfo, Placement, QuitReason, TitleBar, WindowEvent, WindowEventKind, WindowLook,
    WindowOpening, WindowSetup, WindowState,
};
use crate::base::main_thread;
use crate::base::{Outlet, Unheard, background};
use crate::wiring::{self, Hiding, Signal};

use controller::{Controller, REST};
use quits::{Quit, Quits};
use system::{Around, News};

type Window = Controller<native::Native, Wired>;

/// Stands for a departure that the interface began by itself.
const OWN_ACCORD: u32 = 0;

/// How long a window manager may take to put the window above the others.
const PINNING: Duration = Duration::from_millis(300);

static EVENTS: Outlet<WindowEvent> = Outlet::new(Unheard::Dropped);
static STATE: Mutex<Option<WindowState>> = Mutex::new(None);
static QUITS: Mutex<Quits> = Mutex::new(Quits::new());
static TITLE_BAR: Mutex<TitleBar> = Mutex::new(TitleBar {
    height: 0.0,
    holes: Vec::new(),
    maximize_button: None,
});
static CHANGES: Mutex<Option<watch::Sender<()>>> = Mutex::new(None);

thread_local! {
    /// On the main thread only.
    static WINDOW: RefCell<Option<Rc<Window>>> = const { RefCell::new(None) };
}

fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

fn window() -> Option<Rc<Window>> {
    WINDOW.try_with(|window| window.borrow().clone()).ok()?
}

/// For what the system calls: a panic may not go back out to it.
fn with<T>(work: impl FnOnce(&Window) -> T) -> Option<T> {
    let window = window()?;
    let work = std::panic::AssertUnwindSafe(|| work(&window));
    std::panic::catch_unwind(work)
        .inspect_err(|_| log::error!("the window did not get to an event"))
        .ok()
}

struct Wired;

impl Around for Wired {
    fn tell(&self, news: News) {
        match news {
            News::State(state) => {
                *locked(&STATE) = Some(state);
                EVENTS.emit(of_state(state));
                if let Some(changes) = locked(&CHANGES).as_ref() {
                    changes.send_replace(());
                }
                wiring::raise(Signal::WindowVisible(state.visible));
            }
            News::Placement(placement) => EVENTS.emit(WindowEvent {
                kind: WindowEventKind::Placement,
                placement: Some(placement),
                ..NOTHING
            }),
            News::CloseAsked => EVENTS.emit(WindowEvent {
                kind: WindowEventKind::CloseAsked,
                ..NOTHING
            }),
            News::Ready => {
                #[cfg(unix)]
                terminate::watch();
                wiring::raise(Signal::WindowReady);
            }
        }
    }

    fn hides_by_minimizing(&self) -> bool {
        wiring::hiding() == Hiding::Minimize
    }

    fn now(&self) -> Instant {
        Instant::now()
    }

    fn rest(&self) {
        rest_for(REST);
    }
}

fn rest_for(time: Duration) {
    later(time, || {
        if let Some(left) = with(Window::rested).flatten() {
            rest_for(left);
        }
    });
}

/// On the main thread, when it has nothing else nested in it.
fn later(time: Duration, work: impl FnOnce() + Send + 'static) {
    background::spawn(async move {
        tokio::time::sleep(time).await;
        let _ = main_thread::post(native::when(), work);
    });
}

const NOTHING: WindowEvent = WindowEvent {
    kind: WindowEventKind::State,
    state: None,
    placement: None,
    quit: None,
    ticket: None,
};

fn of_state(state: WindowState) -> WindowEvent {
    WindowEvent {
        state: Some(state),
        ..NOTHING
    }
}

fn of_quit(quit: &Quit) -> WindowEvent {
    WindowEvent {
        kind: WindowEventKind::QuitAsked,
        quit: Some(quit.reason),
        ticket: Some(quit.ticket),
        ..NOTHING
    }
}

/// The runner has made the window and the view in it, and has shown neither. Both
/// are what the system calls them: `NSWindow` and `NSView`, `HWND`, `GtkWindow` and
/// `GtkWidget`. Runs on the main thread.
pub fn attach(native_window: *mut c_void, view: *mut c_void) -> Result<(), Failure> {
    if window().is_some() {
        return Err(Failure::new(FailureKind::Invalid, "window.attached"));
    }
    let native = native::Native::attach(native_window, view)?;
    WINDOW.with(|window| {
        window.replace(Some(Rc::new(Controller::new(native, Wired))));
    });
    with(Window::dress);
    Ok(())
}

async fn ask<T: Send + 'static>(
    work: impl FnOnce(&Window) -> Result<T, Failure> + Send + 'static,
) -> Result<T, Failure> {
    main_thread::call(native::when(), move || {
        with(work).unwrap_or_else(|| Err(Failure::new(FailureKind::NotReady, "window.not-there")))
    })
    .await
}

fn tell(work: impl FnOnce(&Window) + Send + 'static) {
    let _ = main_thread::post(native::when(), move || {
        with(work);
    });
}

/// There is an interface to ask, and it is not the page that says why it is not there.
#[cfg(not(target_os = "linux"))]
fn is_ready() -> bool {
    locked(&STATE).is_some() && with(|window| !window.is_failure_page()) == Some(true)
}

/// A Mac only: Cmd+Q, the Dock, or the end of the session, by its `kAEQuitReason`.
/// True when the answer comes later.
#[cfg(target_os = "macos")]
pub fn quit_asked(reason: i32) -> bool {
    let is_ready = is_ready();
    if is_ready {
        native::waits_for_the_answer(true);
        ask_to_quit(native::reason(reason));
    }
    is_ready
}

#[cfg(not(target_os = "macos"))]
pub fn quit_asked(_reason: i32) -> bool {
    false
}

/// The interface decides, and hears where the window was before it is asked.
fn ask_to_quit(reason: QuitReason) -> Option<u32> {
    with(Window::before_quitting);
    let quit = locked(&QUITS).ask(reason)?;
    // Windows may still call the end of its session off without a word, and only the
    // settings are saved until then.
    if !(cfg!(windows) && reason == QuitReason::Session) {
        wiring::raise(Signal::Leaving(true));
    }
    EVENTS.emit(of_quit(&quit));
    Some(quit.ticket)
}

pub fn answer_quit(ticket: u32, leave: bool) {
    if ticket == OWN_ACCORD {
        wiring::raise(Signal::Leaving(leave));
        return;
    }
    let (reason, stays) = {
        let mut quits = locked(&QUITS);
        let Some(reason) = quits.answer(ticket) else {
            return;
        };
        (reason, !leave && quits.open().is_empty())
    };
    if stays {
        wiring::raise(Signal::Leaving(false));
    }
    native::answered(reason, leave);
}

/// The shutdown was called off, and with it the question.
#[cfg(windows)]
fn forget_to_quit(ticket: u32) {
    locked(&QUITS).answer(ticket);
}

fn is_waiting_to_quit(ticket: u32) -> bool {
    locked(&QUITS).is_open(ticket)
}

/// For `wiring`, from any thread, and without an open window nothing at all.
pub fn bring_to_front() {
    tell(Window::bring_to_front);
}

/// For `wiring`, as above.
pub fn toggle_from_outside() {
    tell(|window| {
        if let Err(failure) = window.toggle() {
            log::warn!("the window was not toggled: {failure}");
        }
    });
}

/// For `wiring`: the window is hidden and nothing is left to bring it back with.
pub fn surface_minimized() {
    tell(Window::surface);
}

/// For `wiring`, when another block noticed the computer wake up.
pub fn woke() {
    tell(Window::look_again);
}

/// What the program that was started again got from the desktop, without which Wayland
/// keeps the window in the back. Before [`bring_to_front`].
#[cfg(target_os = "linux")]
pub fn use_activation(token: String) {
    tell(move |window| window.system.use_activation(&token));
}

pub fn listen(sink: impl Fn(WindowEvent) -> bool + Send + 'static) {
    let state = locked(&STATE).map(of_state);
    let quits: Vec<_> = locked(&QUITS).open().iter().map(of_quit).collect();
    EVENTS.listen(state.into_iter().chain(quits), sink);
}

pub async fn open(setup: WindowSetup) -> Result<WindowOpening, Failure> {
    ask(move |window| window.open(&setup)).await
}

pub async fn show() -> Result<(), Failure> {
    ask(Window::show).await
}

pub async fn hide() -> Result<(), Failure> {
    ask(Window::hide).await
}

pub async fn toggle() -> Result<(), Failure> {
    ask(Window::toggle).await
}

pub async fn minimize() -> Result<(), Failure> {
    ask(Window::minimize).await
}

pub async fn toggle_maximized() -> Result<(), Failure> {
    ask(Window::toggle_maximized).await
}

pub async fn leave_full_screen() -> Result<(), Failure> {
    ask(Window::leave_full_screen).await
}

pub async fn set_pinned(pinned: bool) -> Result<bool, Failure> {
    let mut changes = locked(&CHANGES)
        .get_or_insert_with(|| watch::channel(()).0)
        .subscribe();
    if ask(move |window| window.set_pinned(pinned)).await? == pinned {
        return Ok(pinned);
    }
    let _ = tokio::time::timeout(PINNING, async {
        while changes.changed().await.is_ok() {
            if locked(&STATE).is_some_and(|state| state.pinned == pinned) {
                break;
            }
        }
    })
    .await;
    ask(|window| Ok(window.is_pinned())).await
}

/// Called by the interface in the middle of its own work, so it only takes note.
pub fn set_look(look: WindowLook) {
    tell(move |window| window.set_look(look));
}

pub fn set_title_bar(bar: TitleBar) {
    *locked(&TITLE_BAR) = bar;
    #[cfg(target_os = "macos")]
    tell(|window| window.system.bar_changed());
}

#[cfg(windows)]
fn bar_height() -> f64 {
    locked(&TITLE_BAR).height
}

fn spot(at: rules::Point) -> rules::Spot {
    rules::spot(&locked(&TITLE_BAR), at)
}

pub async fn placement_now() -> Result<Option<Placement>, Failure> {
    ask(Window::placement_now).await
}

pub async fn displays() -> Result<Vec<DisplayInfo>, Failure> {
    ask(|window| Ok(window.displays())).await
}
