use flutter_rust_bridge::frb;

use super::common::{Failure, Runs};
use crate::frb_generated::StreamSink;
use crate::tray;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayRowKind {
    Plain,
    Tick,
    Group,
    Line,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayRow {
    pub id: String,
    pub kind: TrayRowKind,
    pub label: String,
    pub shortcut: Option<String>,
    pub enabled: bool,
    pub ticked: bool,
    pub runs: Runs,
    pub children: Vec<TrayRow>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TraySpeed {
    pub up: String,
    pub down: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayPicture {
    pub icon_file: String,
    pub template: bool,
    pub label: String,
    pub speed: Option<TraySpeed>,
    pub rows: Vec<TrayRow>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayOutcome {
    Shown,
    Retrying,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayPlace {
    Present,
    Absent,
    Unknown,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayEventKind {
    Clicked,
    Selected,
    PlaceChanged,
}

/// `id` goes with `Selected`, `place` with `PlaceChanged`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TrayEvent {
    pub kind: TrayEventKind,
    pub id: Option<String>,
    pub place: Option<TrayPlace>,
}

#[frb(sync)]
pub fn tray_events(sink: StreamSink<TrayEvent>) {
    tray::listen(move |event| sink.add(event).is_ok());
}

pub async fn tray_present(picture: TrayPicture) -> Result<TrayOutcome, Failure> {
    tray::present(picture).await
}

#[frb(sync)]
pub fn tray_set_speed(speed: Option<TraySpeed>) {
    tray::set_speed(speed);
}

pub async fn tray_dismiss() -> bool {
    tray::dismiss().await
}
