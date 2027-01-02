//! What anybody else on the computer sees of the stage.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "linux")]
mod wayland;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::windows_of;
#[cfg(target_os = "macos")]
pub use macos::windows_of;
#[cfg(target_os = "linux")]
pub use wayland::{Desktop, evaluate_in_gnome};
#[cfg(windows)]
pub use windows::{cycles_of, windows_of};

/// A window that is on the screen, in the units of the system.
#[derive(Clone, Debug, PartialEq)]
pub struct Seen {
    pub title: String,
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}
