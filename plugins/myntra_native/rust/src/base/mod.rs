//! What more than one block needs. Nothing in here knows a block.

pub mod background;
pub mod bundle;
pub mod edition;
pub mod failure;
pub mod files;
pub mod journal;
pub mod main_thread;
pub mod os_version;
pub mod outlet;

#[cfg(target_os = "linux")]
pub mod bus;
#[cfg(windows)]
pub mod message_thread;
#[cfg(target_os = "linux")]
pub mod program;
#[cfg(windows)]
pub mod win;

pub use failure::{Failure, FailureKind};
pub use outlet::{Outlet, Unheard};
