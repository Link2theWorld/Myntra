//! The system side of Myntra on a desktop. Each block is a folder that knows `base`
//! and its own data in `api`, and no other block; what one block means for another
//! is in `wiring`, and `test/layering_test.dart` keeps it that way.

pub mod api;
pub mod base;
pub mod start;
pub mod table;
pub mod wiring;

pub mod channel;
pub mod diagnostics;
pub mod helper;
pub mod icons;
pub mod launch;
pub mod network;
pub mod proxy;
pub mod shortcuts;
pub mod tray;
pub mod window;

#[rustfmt::skip]
#[allow(clippy::all, clippy::undocumented_unsafe_blocks, clippy::unwrap_used)]
mod frb_generated;
