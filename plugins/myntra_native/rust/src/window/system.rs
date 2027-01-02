//! What a system has to be able to do with the window. Everything runs on the main
//! thread, and may call back into the [`Controller`](super::controller::Controller)
//! before it returns.

use std::time::Instant;

use crate::api::window::WindowLook;
use crate::base::Failure;

use super::rules::{Display, Frame, Point};

/// How the window is now. A minimized one still has the frame it came from.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Glance {
    pub visible: bool,
    pub focused: bool,
    pub minimized: bool,
    pub maximized: bool,
    pub full_screen: bool,
    pub pinned: bool,
    pub frame: Frame,
    pub units: f64,
    pub scale: f64,
}

impl Glance {
    /// The user sees it at a size and a place that can be meant.
    pub fn is_plain(&self) -> bool {
        self.visible && !self.minimized && !self.maximized && !self.full_screen
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Dress {
    /// The interface draws the title bar.
    Own,
    /// For the page that says why Myntra could not start.
    System,
}

pub trait System {
    /// A saved place is divided by the scale of the window, which is saved with it.
    const SAVES_SCALE: bool;
    /// The logical height of a title bar that has to stay in reach.
    const TITLE: f64;
    /// A hidden window has no place, and has to be put back each time it is shown.
    const FORGETS_WHEN_HIDDEN: bool;

    fn glance(&self) -> Glance;
    fn displays(&self) -> Vec<Display>;
    fn pointer(&self) -> Option<Point>;
    fn can_position(&self) -> bool;
    fn can_pin(&self) -> bool;
    /// The system says when the user lets go of the window, with
    /// [`Controller::let_go`](super::controller::Controller::let_go).
    fn is_held(&self) -> bool {
        false
    }

    fn dress(&self, dress: Dress);
    fn set_title(&self, title: &str);
    fn set_look(&self, look: WindowLook);
    fn place(&self, frame: Frame);

    /// To the front and with the keyboard, whatever it was before.
    fn raise(&self, maximized: bool) -> Result<(), Failure>;
    fn conceal(&self) -> Result<(), Failure>;
    fn minimize(&self) -> Result<(), Failure>;
    /// From hidden to minimized, without coming to the front.
    fn surface(&self) -> Result<(), Failure>;
    fn maximize(&self) -> Result<(), Failure>;
    fn restore(&self, frame: Frame) -> Result<(), Failure>;
    fn leave_full_screen(&self) -> Result<(), Failure>;
    fn set_pinned(&self, pinned: bool) -> Result<(), Failure>;

    /// Starts to listen for what keeps the screen from being seen.
    fn watch_screen(&self);
    /// Ends the program of a window that only says why it could not start.
    fn end(&self);
}

/// What the controller needs from around it, so that tests can play that too.
pub trait Around {
    fn tell(&self, news: News);
    fn hides_by_minimizing(&self) -> bool;
    fn now(&self) -> Instant;
    /// Calls `Controller::rested` after a while.
    fn rest(&self);
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum News {
    State(crate::api::window::WindowState),
    Placement(crate::api::window::Placement),
    CloseAsked,
    /// The window is ready, and still hidden.
    Ready,
}
