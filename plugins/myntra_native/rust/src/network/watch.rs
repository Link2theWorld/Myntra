//! Looks whenever the system says that something may have changed, and does nothing in
//! between. What the system says is never taken for a change by itself.

use std::collections::BTreeSet;
use std::future::pending;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use tokio::sync::Notify;
use tokio::time::{Instant, sleep_until};

use super::reporter::Reporter;
use super::scene::{Own, Photo, Scene};
use crate::api::network::{NetworkCause, NetworkMoment};
use crate::base::Failure;

/// The system changes one thing after the other. Looking a moment later sees them all,
/// and a hundred containers starting at once cost a few looks.
const GATHER: Duration = Duration::from_millis(30);
const LONGEST_PAUSE: Duration = Duration::from_secs(30);

pub trait System: Send + 'static {
    /// Listens until it is dropped.
    type Ears: Send;

    fn listen(&self, bell: &Bell) -> impl Future<Output = Result<Self::Ears, Failure>> + Send;

    fn look(&self) -> impl Future<Output = Result<Scene, Failure>> + Send;
}

#[derive(Clone, Default)]
pub struct Bell(Arc<Inner>);

#[derive(Default)]
struct Inner {
    rung: Notify,
    heard: Mutex<Heard>,
}

#[derive(Default)]
struct Heard {
    has_woken: bool,
    deaf: Option<Failure>,
    own: Option<Option<String>>,
}

impl Bell {
    pub fn ring(&self) {
        self.0.rung.notify_one();
    }

    pub fn woke(&self) {
        self.heard().has_woken = true;
        self.ring();
    }

    /// Nothing more will come from the one who listened.
    pub fn deaf(&self, failure: Failure) {
        self.heard().deaf = Some(failure);
        self.ring();
    }

    pub fn own(&self, name: Option<String>) {
        self.heard().own = Some(name);
        self.ring();
    }

    fn take(&self) -> Heard {
        std::mem::take(&mut *self.heard())
    }

    fn heard(&self) -> MutexGuard<'_, Heard> {
        self.0.heard.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub async fn run(system: impl System, bell: Bell, tell: impl Fn(NetworkMoment) + Send) {
    let mut watch = Watch::default();
    let mut ears = None;
    let mut retry = Retry::new();
    loop {
        let heard = bell.take();
        let mut also = BTreeSet::new();
        if heard.has_woken {
            also.insert(NetworkCause::Woke);
        }
        if let Some(failure) = heard.deaf {
            ears = None;
            retry.later(&failure);
        }
        if ears.is_none() && retry.is_due() {
            match system.listen(&bell).await {
                Ok(listening) => {
                    ears = Some(listening);
                    retry.succeeded();
                    also.insert(NetworkCause::WatchRestarted);
                }
                Err(failure) => retry.later(&failure),
            }
        }
        watch.rename(heard.own);
        // After it listens, so that nothing falls between the two.
        match system.look().await {
            Ok(scene) => {
                for moment in watch.compare(scene, also) {
                    tell(moment);
                }
            }
            Err(failure) => {
                ears = None;
                if retry.at.is_none() {
                    retry.later(&failure);
                }
            }
        }
        if let Some(moment) = watch.reporter.settle(Instant::now()) {
            tell(moment);
        }

        let due = watch.reporter.due();
        tokio::select! {
            () = bell.0.rung.notified() => {
                let gathered = Instant::now() + GATHER;
                sleep_until(due.map_or(gathered, |due| gathered.min(due))).await;
            }
            () = at(due) => {}
            () = at(retry.at) => {}
        }
    }
}

async fn at(time: Option<Instant>) {
    match time {
        Some(time) => sleep_until(time).await,
        None => pending().await,
    }
}

#[derive(Default)]
struct Watch {
    reporter: Reporter,
    own: Own,
    is_renamed: bool,
    last: Option<Scene>,
}

impl Watch {
    fn rename(&mut self, name: Option<Option<String>>) {
        if let Some(name) = name {
            self.own.rename(name);
            self.is_renamed = true;
        }
    }

    fn compare(&mut self, scene: Scene, also: BTreeSet<NetworkCause>) -> Vec<NetworkMoment> {
        let now = Instant::now();
        let is_renamed = std::mem::take(&mut self.is_renamed);
        self.own.learn(&scene);
        // With another name the last one has to be seen in another light as well, or the
        // difference would look like a change.
        let renamed = self
            .last
            .as_ref()
            .filter(|_| is_renamed)
            .and_then(|last| self.reporter.adopt(Photo::of(last, &self.own), now));
        let changed = self.reporter.see(Photo::of(&scene, &self.own), also, now);
        self.last = Some(scene);
        renamed.into_iter().chain(changed).collect()
    }
}

/// When to listen again after it broke off: soon, then less and less often.
struct Retry {
    at: Option<Instant>,
    pause: Duration,
    since: Instant,
}

impl Retry {
    fn new() -> Self {
        let now = Instant::now();
        Self {
            at: Some(now),
            pause: Duration::ZERO,
            since: now,
        }
    }

    fn is_due(&self) -> bool {
        self.at.is_some_and(|at| at <= Instant::now())
    }

    fn succeeded(&mut self) {
        self.at = None;
        self.since = Instant::now();
        if !self.pause.is_zero() {
            log::info!("listening for changes of the network again");
        }
    }

    fn later(&mut self, failure: &Failure) {
        let now = Instant::now();
        if self.at.is_none() && now - self.since > LONGEST_PAUSE {
            self.pause = Duration::ZERO;
        }
        let pause = (self.pause * 2).clamp(Duration::from_secs(1), LONGEST_PAUSE);
        self.at = Some(now + pause);
        if self.pause != pause {
            log::warn!("deaf to changes of the network, trying again in {pause:?}: {failure}");
        }
        self.pause = pause;
    }
}
