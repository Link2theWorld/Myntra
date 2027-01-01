use crate::api::common::{Failure, unfinished};
use crate::api::launch::{AutostartStatus, AutostartWish, IncomingLink};

const UNFINISHED: &str = "launch.unfinished";

/// Before the application has finished launching, on a Mac only.
pub fn app_will_launch() {}

/// Windows, before there is a window: true when another Myntra is running and has
/// taken over what this one was started with, so this one has to leave.
pub fn claim() -> bool {
    false
}

/// Linux: the command line of this start or of a later one, and what lets the
/// window come to the front.
pub fn deliver(_arguments: Vec<String>, _activation: Option<String>) {}

pub fn started_at_login() -> bool {
    false
}

pub fn listen(_sink: impl Fn(IncomingLink) -> bool + Send + 'static) {}

pub fn accept(_id: u32) {}

pub async fn read_autostart() -> Result<AutostartStatus, Failure> {
    unfinished(UNFINISHED)
}

pub async fn reconcile_autostart(_wish: AutostartWish) -> Result<AutostartStatus, Failure> {
    unfinished(UNFINISHED)
}

pub async fn write_autostart(_enabled: bool) -> Result<AutostartStatus, Failure> {
    unfinished(UNFINISHED)
}

pub async fn open_autostart_settings() -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn register_schemes() -> Result<Vec<String>, Failure> {
    unfinished(UNFINISHED)
}

pub async fn reveal(_path: String) -> Result<(), Failure> {
    unfinished(UNFINISHED)
}

pub async fn machine_dword(_key: String, _value: String) -> Option<u32> {
    None
}
