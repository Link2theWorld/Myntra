use crate::api::common::{Failure, unfinished};
use crate::api::proxy::{ProxyHold, ProxyNotice, ProxyReport, ProxyWish};

const UNFINISHED: &str = "proxy.unfinished";

/// `--clear-stale-proxy`, which the installer runs: the exit code, zero once no
/// proxy of ours is left behind.
pub fn clear_stale() -> i32 {
    1
}

/// `--watch-system-proxy`: stays until the Myntra that started it is gone, and puts
/// the proxy settings back unless that one already has.
pub fn watch() -> i32 {
    1
}

/// From `wiring`. Once Myntra is on its way out nothing may turn the proxy on again,
/// until the way out is called off.
pub fn set_leaving(_leaving: bool) {}

pub fn listen(_sink: impl Fn(ProxyNotice) -> bool + Send + 'static) {}

pub async fn take_over(_wish: ProxyWish) -> Result<ProxyReport, Failure> {
    unfinished(UNFINISHED)
}

pub async fn restore() -> Result<ProxyReport, Failure> {
    unfinished(UNFINISHED)
}

pub async fn clear_leftovers(_mixed_port: u16) -> Result<ProxyReport, Failure> {
    unfinished(UNFINISHED)
}

pub async fn inspect() -> Result<ProxyHold, Failure> {
    unfinished(UNFINISHED)
}
