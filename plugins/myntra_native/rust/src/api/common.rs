use std::sync::LazyLock;

use flutter_rust_bridge::frb;

use crate::base::{self, background, journal};
use crate::frb_generated::StreamSink;
use crate::start;

pub static FLUTTER_RUST_BRIDGE_HANDLER: LazyLock<background::Handler> =
    LazyLock::new(background::handler);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FailureKind {
    Unsupported,
    NotReady,
    Denied,
    NeedsAdmin,
    ManagedByAdmin,
    Busy,
    TimedOut,
    Invalid,
    Closed,
    Other,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Failure {
    pub kind: FailureKind,
    pub code: String,
    pub os_code: Option<i32>,
    pub detail: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Identity {
    pub display_name: String,
    pub app_id: String,
    pub schemes: Vec<String>,
    pub data_dir: String,
    pub cache_dir: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LogLine {
    /// 0 is the finest, 4 an error.
    pub level: u8,
    pub block: String,
    pub text: String,
}

/// What the system side has already done by the time the interface is told.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Runs {
    NotifyOnly,
    ShowWindow,
    ToggleWindow,
}

#[frb(sync)]
pub fn start(edition: String, safe_mode: bool) -> Result<Identity, Failure> {
    start::start(&edition, safe_mode)
}

#[frb(sync)]
pub fn logs(sink: StreamSink<LogLine>) {
    journal::listen(move |line| sink.add(line).is_ok());
}

pub(crate) fn unfinished<T>(code: &'static str) -> Result<T, Failure> {
    Err(base::Failure::unsupported(code))
}
