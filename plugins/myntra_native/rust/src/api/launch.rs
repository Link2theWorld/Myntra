use flutter_rust_bridge::frb;

use super::common::Failure;
use crate::frb_generated::StreamSink;
use crate::{launch, start};

#[derive(Clone, PartialEq, Eq)]
pub struct IncomingLink {
    pub id: u32,
    pub url: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AutostartStatus {
    Enabled,
    Disabled,
    TurnedOffBySystem,
    NeedsApproval,
    Unsupported,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AutostartWish {
    pub enabled: bool,
    pub version: String,
    pub last_written_version: Option<String>,
}

#[frb(sync)]
pub fn launch_started_at_login() -> bool {
    launch::started_at_login()
}

#[frb(sync)]
pub fn launch_links(sink: StreamSink<IncomingLink>) {
    launch::listen(move |link| sink.add(link).is_ok());
}

#[frb(sync)]
pub fn launch_accept_link(id: u32) {
    launch::accept(id);
}

pub async fn autostart_read() -> Result<AutostartStatus, Failure> {
    launch::read_autostart().await
}

pub async fn autostart_reconcile(wish: AutostartWish) -> Result<AutostartStatus, Failure> {
    if start::is_safe_mode() {
        return launch::read_autostart().await;
    }
    launch::reconcile_autostart(wish).await
}

pub async fn autostart_write(enabled: bool) -> Result<AutostartStatus, Failure> {
    if start::is_safe_mode() {
        return launch::read_autostart().await;
    }
    launch::write_autostart(enabled).await
}

pub async fn autostart_open_settings() -> Result<(), Failure> {
    launch::open_autostart_settings().await
}

pub async fn schemes_register() -> Result<Vec<String>, Failure> {
    if start::is_safe_mode() {
        return Ok(Vec::new());
    }
    launch::register_schemes().await
}

pub async fn reveal(path: String) -> Result<(), Failure> {
    launch::reveal(path).await
}

pub async fn machine_dword(key: String, value: String) -> Option<u32> {
    launch::machine_dword(key, value).await
}
