//! Tells when the computer is on another network. Each system says that something may
//! have changed and gives a picture of how things are now; what counts as a change,
//! and how often it is told, is the same everywhere.

mod reporter;
mod scene;
#[cfg(test)]
mod trials;
mod watch;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
use linux as system;
#[cfg(target_os = "macos")]
use macos as system;
#[cfg(windows)]
use windows as system;

use std::sync::{LazyLock, Mutex, MutexGuard, Once, PoisonError};

use watch::Bell;

use crate::api::network::{NetworkMoment, NetworkPhase};
use crate::base::{Outlet, Unheard, background};
use crate::wiring::{Signal, raise};

static BELL: LazyLock<Bell> = LazyLock::new(Bell::default);
static LATEST: Mutex<Option<NetworkMoment>> = Mutex::new(None);
static MOMENTS: Outlet<NetworkMoment> = Outlet::new(Unheard::Dropped);

/// The first listener starts the one watch there is, and nothing ever ends it.
pub fn listen(sink: impl Fn(NetworkMoment) -> bool + Send + 'static) {
    {
        let latest = latest();
        let now = latest.as_ref().map(|moment| NetworkMoment {
            phase: NetworkPhase::Baseline,
            causes: Vec::new(),
            ..moment.clone()
        });
        MOMENTS.listen(now, sink);
    }
    static STARTED: Once = Once::new();
    STARTED.call_once(|| {
        background::spawn(watch::run(system::here(), BELL.clone(), tell));
        system::hear_waking(|| raise(Signal::Woke));
    });
}

pub fn set_own_tunnel(name: Option<String>) {
    BELL.own(name);
}

pub fn woke() {
    BELL.woke();
}

fn tell(moment: NetworkMoment) {
    log::info!(
        "{:?} {}: {:?}, {}{}",
        moment.phase,
        moment.sequence,
        moment.causes,
        if moment.online { "online" } else { "offline" },
        if moment.other_vpn {
            ", another VPN"
        } else {
            ""
        },
    );
    let mut latest = latest();
    *latest = Some(moment.clone());
    MOMENTS.emit(moment);
}

/// Held while a moment goes out, so that a new listener neither misses it nor hears it
/// twice.
fn latest() -> MutexGuard<'static, Option<NetworkMoment>> {
    LATEST.lock().unwrap_or_else(PoisonError::into_inner)
}
