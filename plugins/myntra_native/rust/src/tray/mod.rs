//! The icon in the tray, and the menu below it.

mod engine;
mod rules;
mod system;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

use std::sync::{LazyLock, Mutex, MutexGuard, PoisonError};

#[cfg(target_os = "linux")]
use linux::Real;
#[cfg(target_os = "macos")]
use macos::Real;
#[cfg(windows)]
use windows::Real;

use engine::{Engine, Happening};

/// For the window, which on Wayland needs one to come to the front after a click.
#[cfg(target_os = "linux")]
pub use linux::take_activation_token;

use crate::api::common::Failure;
use crate::api::tray::{TrayEvent, TrayEventKind, TrayOutcome, TrayPicture, TrayPlace, TraySpeed};
use crate::base::{Outlet, Unheard, background};
use crate::wiring::{Signal, raise};

static EVENTS: Outlet<TrayEvent> = Outlet::new(Unheard::Dropped);
static TRAY: LazyLock<Engine<Real>> = LazyLock::new(|| {
    Engine::new(
        Real::new,
        |task| {
            background::spawn(task);
        },
        tell,
    )
});

/// A Mac and Windows always have somewhere to show it.
static PLACE: Mutex<TrayPlace> = Mutex::new(if cfg!(target_os = "linux") {
    TrayPlace::Unknown
} else {
    TrayPlace::Present
});

fn place() -> MutexGuard<'static, TrayPlace> {
    PLACE.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The window first: the interface may be busy for a while.
fn tell(happening: Happening) {
    let (signal, event) = match happening {
        Happening::Clicked => (
            Signal::TrayClicked,
            TrayEvent {
                kind: TrayEventKind::Clicked,
                id: None,
                place: None,
            },
        ),
        Happening::Chosen(id, runs) => (
            Signal::Chosen(runs),
            TrayEvent {
                kind: TrayEventKind::Selected,
                id: Some(id),
                place: None,
            },
        ),
        Happening::Place(now) => {
            if std::mem::replace(&mut *place(), now) == now {
                return;
            }
            (Signal::TrayPlace(now), event_of(now))
        }
    };
    raise(signal);
    EVENTS.emit(event);
}

fn event_of(place: TrayPlace) -> TrayEvent {
    TrayEvent {
        kind: TrayEventKind::PlaceChanged,
        id: None,
        place: Some(place),
    }
}

pub fn listen(sink: impl Fn(TrayEvent) -> bool + Send + 'static) {
    // Read only once the outlet is ours, so that no change falls in between.
    EVENTS.listen(std::iter::once_with(|| event_of(*place())), sink);
    if cfg!(target_os = "linux") {
        TRAY.start();
    }
}

pub async fn present(picture: TrayPicture) -> Result<TrayOutcome, Failure> {
    TRAY.present(picture).await
}

pub fn set_speed(speed: Option<TraySpeed>) {
    TRAY.set_speed(speed);
}

pub async fn dismiss() -> bool {
    TRAY.dismiss().await
}
