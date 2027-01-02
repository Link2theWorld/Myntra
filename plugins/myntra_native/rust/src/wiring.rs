//! What one block means for another. A block says what happened with [`raise`], from
//! any thread, before it tells the interface; everything that follows is here.
//!
//! 1. A click on the tray, its "show", a second start and a link bring the window up.
//! 2. The hotkey for the window turns it on and off.
//! 3. Where nothing shows a tray, hiding the window minimizes it instead.
//! 4. Once Myntra is leaving, the system proxy can only be put back, or left to the next
//!    version.
//! 5. Waking up reaches the window and the network.

use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::api::common::Runs;
use crate::api::tray::TrayPlace;
use crate::base::background;
use crate::{network, proxy, window};

/// A desktop often has its tray ready later than what starts at login. A window that
/// was never shown waits this long for one.
const TRAY_PATIENCE: Duration = Duration::from_secs(10);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Signal {
    /// The icon in the tray.
    TrayClicked,
    /// A row of the tray menu, or a hotkey, with what it is to do by itself.
    Chosen(Runs),
    /// Myntra was started again, or its icon in the Dock was clicked.
    StartedAgain,
    LinkArrived,
    TrayPlace(TrayPlace),
    /// The window is ready, and hidden.
    WindowReady,
    /// Also raised with the state the window already has.
    WindowVisible(bool),
    /// That Myntra leaves is settled, and not only asked about. None when it stays after
    /// all.
    Leaving(Option<Farewell>),
    Woke,
}

/// What becomes of the system proxy when Myntra is gone.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Farewell {
    /// It is put back: the user quits, or the session is over.
    Quit,
    /// It stays, and the next version goes on with it.
    Update,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Hiding {
    Hide,
    /// Nothing would bring a hidden window back.
    Minimize,
}

pub fn raise(signal: Signal) {
    let asked = locked().handle(signal);
    for step in asked {
        perform(step);
    }
}

/// What a second start, a click on the tray or a hotkey got from the desktop, without
/// which Wayland keeps the window in the back. Ahead of the signal that calls for it.
#[cfg(target_os = "linux")]
pub fn activate(token: String) {
    window::use_activation(token);
}

/// What the window does when it is asked to hide.
pub fn hiding() -> Hiding {
    locked().hiding()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Step {
    BringToFront,
    Toggle,
    Surface,
    Wait,
    ProxyLeaving(Option<Farewell>),
    WakeNetwork,
    WakeWindow,
}

fn perform(step: Step) {
    match step {
        Step::BringToFront => window::bring_to_front(),
        Step::Toggle => window::toggle_from_outside(),
        Step::Surface => window::surface_minimized(),
        Step::ProxyLeaving(farewell) => proxy::set_leaving(farewell),
        Step::WakeNetwork => network::woke(),
        Step::WakeWindow => window::woke(),
        Step::Wait => {
            background::spawn(async {
                tokio::time::sleep(TRAY_PATIENCE).await;
                let asked = locked().patience_over();
                for step in asked {
                    perform(step);
                }
            });
        }
    }
}

static LINKS: Mutex<Links> = Mutex::new(Links::new(if cfg!(target_os = "linux") {
    TrayPlace::Unknown
} else {
    TrayPlace::Present
}));

fn locked() -> MutexGuard<'static, Links> {
    LINKS.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Links {
    tray: TrayPlace,
    is_ready: bool,
    is_visible: bool,
    /// The window was up once, or has waited long enough for a tray.
    is_settled: bool,
    farewell: Option<Farewell>,
}

impl Links {
    const fn new(tray: TrayPlace) -> Self {
        Self {
            tray,
            is_ready: false,
            is_visible: false,
            is_settled: false,
            farewell: None,
        }
    }

    fn handle(&mut self, signal: Signal) -> Vec<Step> {
        match signal {
            Signal::TrayClicked
            | Signal::StartedAgain
            | Signal::LinkArrived
            | Signal::Chosen(Runs::ShowWindow) => vec![Step::BringToFront],
            Signal::Chosen(Runs::ToggleWindow) => vec![Step::Toggle],
            Signal::Chosen(Runs::NotifyOnly) => Vec::new(),
            Signal::TrayPlace(place) => {
                self.tray = place;
                self.surface()
            }
            Signal::WindowReady if self.is_ready => Vec::new(),
            Signal::WindowReady => {
                self.is_ready = true;
                vec![Step::Wait]
            }
            Signal::WindowVisible(is_visible) => {
                self.is_visible = is_visible;
                self.is_settled |= is_visible;
                Vec::new()
            }
            // Who comes second goes along with what is under way.
            Signal::Leaving(farewell) if farewell.is_some() == self.farewell.is_some() => {
                Vec::new()
            }
            Signal::Leaving(farewell) => {
                self.farewell = farewell;
                vec![Step::ProxyLeaving(farewell)]
            }
            Signal::Woke => vec![Step::WakeNetwork, Step::WakeWindow],
        }
    }

    fn patience_over(&mut self) -> Vec<Step> {
        if std::mem::replace(&mut self.is_settled, true) {
            return Vec::new();
        }
        self.surface()
    }

    fn surface(&self) -> Vec<Step> {
        let is_lost = self.is_ready && self.is_settled && !self.is_visible;
        if is_lost && self.hiding() == Hiding::Minimize {
            vec![Step::Surface]
        } else {
            Vec::new()
        }
    }

    fn hiding(&self) -> Hiding {
        if self.farewell.is_some() || self.tray == TrayPlace::Present {
            Hiding::Hide
        } else {
            Hiding::Minimize
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn linux() -> Links {
        Links::new(TrayPlace::Unknown)
    }

    #[test]
    fn whatever_calls_for_the_window_brings_it_up() {
        for signal in [
            Signal::TrayClicked,
            Signal::StartedAgain,
            Signal::LinkArrived,
            Signal::Chosen(Runs::ShowWindow),
        ] {
            assert_eq!(linux().handle(signal), [Step::BringToFront], "{signal:?}");
        }
        assert_eq!(
            linux().handle(Signal::Chosen(Runs::ToggleWindow)),
            [Step::Toggle]
        );
        assert_eq!(linux().handle(Signal::Chosen(Runs::NotifyOnly)), []);
    }

    #[test]
    fn hiding_needs_a_tray_that_is_there_for_sure() {
        let mut links = linux();
        assert_eq!(links.hiding(), Hiding::Minimize);
        links.handle(Signal::TrayPlace(TrayPlace::Present));
        assert_eq!(links.hiding(), Hiding::Hide);
        links.handle(Signal::TrayPlace(TrayPlace::Absent));
        assert_eq!(links.hiding(), Hiding::Minimize);
    }

    #[test]
    fn a_hidden_window_comes_back_when_the_tray_goes() {
        let mut links = linux();
        links.handle(Signal::WindowReady);
        links.handle(Signal::TrayPlace(TrayPlace::Present));
        links.handle(Signal::WindowVisible(true));
        assert_eq!(links.handle(Signal::TrayPlace(TrayPlace::Absent)), []);
        links.handle(Signal::TrayPlace(TrayPlace::Present));
        links.handle(Signal::WindowVisible(false));
        assert_eq!(
            links.handle(Signal::TrayPlace(TrayPlace::Absent)),
            [Step::Surface]
        );
    }

    #[test]
    fn a_silent_start_gives_the_tray_time_to_appear() {
        let mut links = linux();
        assert_eq!(links.handle(Signal::WindowReady), [Step::Wait]);
        assert_eq!(links.handle(Signal::WindowReady), []);
        assert_eq!(links.handle(Signal::TrayPlace(TrayPlace::Absent)), []);
        assert_eq!(links.patience_over(), [Step::Surface]);

        let mut links = linux();
        links.handle(Signal::WindowReady);
        links.handle(Signal::TrayPlace(TrayPlace::Present));
        assert_eq!(links.patience_over(), []);
        assert_eq!(
            links.handle(Signal::TrayPlace(TrayPlace::Absent)),
            [Step::Surface]
        );
    }

    #[test]
    fn a_window_shown_at_once_does_not_wait_for_the_tray() {
        let mut links = linux();
        links.handle(Signal::WindowReady);
        links.handle(Signal::WindowVisible(true));
        links.handle(Signal::WindowVisible(false));
        assert_eq!(links.patience_over(), []);
        assert_eq!(
            links.handle(Signal::TrayPlace(TrayPlace::Absent)),
            [Step::Surface]
        );
    }

    #[test]
    fn leaving_hides_for_good_and_only_lets_the_proxy_be_put_back() {
        let mut links = linux();
        links.handle(Signal::WindowReady);
        links.handle(Signal::WindowVisible(true));
        assert_eq!(
            links.handle(Signal::Leaving(Some(Farewell::Quit))),
            [Step::ProxyLeaving(Some(Farewell::Quit))]
        );
        assert_eq!(links.hiding(), Hiding::Hide);
        links.handle(Signal::WindowVisible(false));
        assert_eq!(links.handle(Signal::TrayPlace(TrayPlace::Absent)), []);
        assert_eq!(
            links.handle(Signal::Leaving(None)),
            [Step::ProxyLeaving(None)]
        );
        assert_eq!(links.hiding(), Hiding::Minimize);
    }

    #[test]
    fn who_wants_to_end_it_as_well_does_not_change_what_becomes_of_the_proxy() {
        for first in [Farewell::Update, Farewell::Quit] {
            let mut links = linux();
            links.handle(Signal::Leaving(Some(first)));
            for second in [Farewell::Update, Farewell::Quit] {
                assert_eq!(links.handle(Signal::Leaving(Some(second))), []);
            }
            assert_eq!(links.farewell, Some(first));
        }
        assert_eq!(linux().handle(Signal::Leaving(None)), []);
    }

    #[test]
    fn waking_up_reaches_the_network_and_the_window() {
        assert_eq!(
            linux().handle(Signal::Woke),
            [Step::WakeNetwork, Step::WakeWindow]
        );
    }

    #[test]
    fn without_an_open_window_or_a_block_a_signal_does_nothing() {
        for signal in [Signal::TrayClicked, Signal::Woke, Signal::Leaving(None)] {
            raise(signal);
        }
    }
}
