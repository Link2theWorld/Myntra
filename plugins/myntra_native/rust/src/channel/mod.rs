use crate::api::channel::{ChannelAddress, ChannelEvent, SendOutcome};
use crate::api::common::{Failure, unfinished};

pub async fn open() -> Result<ChannelAddress, Failure> {
    unfinished("channel.unfinished")
}

pub fn listen(_id: u32, _sink: impl Fn(ChannelEvent) -> bool + Send + 'static) {}

pub fn core_started(_id: u32, _pid: Option<u32>) {}

pub fn send(_id: u32, _body: Vec<u8>, _urgent: bool) -> SendOutcome {
    SendOutcome::Closed
}

pub fn consumed(_id: u32, _bytes: u32) {}

pub async fn close(_id: u32) {}

/// The address of that much memory, which is still this side's.
pub fn room(_id: u32, _length: u32) -> Result<i64, SendOutcome> {
    Err(SendOutcome::Closed)
}

pub fn send_filled(_id: u32, _address: i64, _length: u32, _urgent: bool) -> SendOutcome {
    SendOutcome::Closed
}
