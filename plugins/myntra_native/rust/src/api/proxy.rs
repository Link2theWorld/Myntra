use flutter_rust_bridge::frb;

use super::common::{Failure, FailureKind};
use crate::frb_generated::StreamSink;
use crate::{proxy, start};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProxyWish {
    pub port: u16,
    pub bypass: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProxySkip {
    pub place: String,
    pub reason: FailureKind,
    pub os_code: Option<i32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProxyOutcome {
    Done,
    Partly,
    NothingToDo,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ProxyReport {
    pub outcome: ProxyOutcome,
    pub skipped: Vec<ProxySkip>,
    pub dropped_bypass: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProxyHold {
    NotHeld,
    Held,
    ChangedByOthers,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProxyNotice {
    ChangedByOthers,
    NewPlaceCovered,
}

#[frb(sync)]
pub fn proxy_notices(sink: StreamSink<ProxyNotice>) {
    proxy::listen(move |notice| sink.add(notice).is_ok());
}

pub async fn proxy_take_over(wish: ProxyWish) -> Result<ProxyReport, Failure> {
    if start::is_safe_mode() {
        return Ok(untouched());
    }
    proxy::take_over(wish).await
}

pub async fn proxy_restore() -> Result<ProxyReport, Failure> {
    if start::is_safe_mode() {
        return Ok(untouched());
    }
    proxy::restore().await
}

pub async fn proxy_clear_leftovers(mixed_port: u16) -> Result<ProxyReport, Failure> {
    if start::is_safe_mode() {
        return Ok(untouched());
    }
    proxy::clear_leftovers(mixed_port).await
}

pub async fn proxy_inspect() -> Result<ProxyHold, Failure> {
    if start::is_safe_mode() {
        return Ok(ProxyHold::NotHeld);
    }
    proxy::inspect().await
}

fn untouched() -> ProxyReport {
    ProxyReport {
        outcome: ProxyOutcome::NothingToDo,
        skipped: Vec::new(),
        dropped_bypass: Vec::new(),
    }
}
