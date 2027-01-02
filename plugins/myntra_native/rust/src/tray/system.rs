use std::future::Future;

use super::rules::{Change, Look};
use crate::api::common::Failure;

/// Why the tray is not there, and when it may be worth trying again.
#[derive(Debug)]
pub enum Hitch {
    Later(Failure),
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    Told(Failure),
}

/// The few things a system has to be able to do. All the rest is the same on each,
/// and is checked with one that only pretends.
pub trait System: Send + 'static {
    type Icon: Clone + Send + Sync + 'static;

    /// Elsewhere a new speed is not even a reason to wake up.
    const SHOWS_SPEED: bool;

    /// `file` is the one at scale 1, and a failure names it.
    fn load(file: &str) -> impl Future<Output = Result<Self::Icon, Failure>> + Send;

    fn show(
        &mut self,
        look: &Look<Self::Icon>,
        change: Change,
    ) -> impl Future<Output = Result<(), Hitch>> + Send;

    fn remove(&mut self) -> impl Future<Output = bool> + Send;
}
