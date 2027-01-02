use flutter_rust_bridge::frb;

use super::common::Failure;
use crate::frb_generated::StreamSink;
use crate::window;

/// Logical pixels, from the top left of the main display.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Area {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placement {
    pub left: Option<f64>,
    pub top: Option<f64>,
    pub width: f64,
    pub height: f64,
    pub scale: Option<f64>,
    pub maximized: bool,
}

/// `background` is 0xAARRGGBB, and always opaque.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WindowLook {
    pub background: u32,
    pub dark: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct WindowSetup {
    pub title: String,
    pub placement: Option<Placement>,
    pub look: WindowLook,
    pub failure_page: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WindowState {
    pub revision: u32,
    pub visible: bool,
    pub focused: bool,
    pub minimized: bool,
    pub maximized: bool,
    pub full_screen: bool,
    pub pinned: bool,
    pub screen_dark: bool,
    pub bounds: Area,
    pub scale: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WindowOpening {
    pub state: WindowState,
    pub can_position: bool,
    pub can_pin: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WindowEventKind {
    State,
    Placement,
    CloseAsked,
    QuitAsked,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum QuitReason {
    User,
    Session,
    Installer,
    Signal,
}

/// `state` goes with `State`, `placement` with `Placement`, `quit` and the `ticket`
/// to answer it by with `QuitAsked`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct WindowEvent {
    pub kind: WindowEventKind,
    pub state: Option<WindowState>,
    pub placement: Option<Placement>,
    pub quit: Option<QuitReason>,
    pub ticket: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct DisplayInfo {
    pub area: Area,
    pub work_area: Area,
    pub scale: f64,
    pub primary: bool,
}

/// In the coordinates of the interface, from the top left of the window.
#[derive(Clone, Debug, PartialEq)]
pub struct TitleBar {
    pub height: f64,
    pub holes: Vec<Area>,
    pub maximize_button: Option<Area>,
}

#[frb(sync)]
pub fn window_events(sink: StreamSink<WindowEvent>) {
    window::listen(move |event| sink.add(event).is_ok());
}

pub async fn window_open(setup: WindowSetup) -> Result<WindowOpening, Failure> {
    window::open(setup).await
}

pub async fn window_show() -> Result<(), Failure> {
    window::show().await
}

pub async fn window_hide() -> Result<(), Failure> {
    window::hide().await
}

pub async fn window_toggle() -> Result<(), Failure> {
    window::toggle().await
}

pub async fn window_minimize() -> Result<(), Failure> {
    window::minimize().await
}

pub async fn window_toggle_maximized() -> Result<(), Failure> {
    window::toggle_maximized().await
}

pub async fn window_leave_full_screen() -> Result<(), Failure> {
    window::leave_full_screen().await
}

pub async fn window_set_pinned(pinned: bool) -> Result<bool, Failure> {
    window::set_pinned(pinned).await
}

#[frb(sync)]
pub fn window_set_look(look: WindowLook) {
    window::set_look(look);
}

#[frb(sync)]
pub fn window_set_title_bar(bar: TitleBar) {
    window::set_title_bar(bar);
}

#[frb(sync)]
pub fn window_set_leaving(is_leaving: bool, for_update: bool) {
    window::set_leaving(is_leaving, for_update);
}

#[frb(sync)]
pub fn window_answer_quit(ticket: u32, leave: bool) {
    window::answer_quit(ticket, leave);
}

pub async fn window_placement_now() -> Result<Option<Placement>, Failure> {
    window::placement_now().await
}

pub async fn window_displays() -> Result<Vec<DisplayInfo>, Failure> {
    window::displays().await
}
