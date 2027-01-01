use flutter_rust_bridge::for_generated::DcoCodec;
use flutter_rust_bridge::frb;

use super::common::Failure;
use crate::channel;
use crate::frb_generated::StreamSink;

#[derive(Clone, PartialEq, Eq)]
pub struct ChannelAddress {
    pub id: u32,
    pub address: String,
    pub secret: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ChannelEventKind {
    Connected,
    Message,
    Closed,
}

/// `pid` goes with `Connected`, `body` with `Message`, and a `Closed` without a
/// `failure` is the other side hanging up.
#[derive(Clone, PartialEq, Eq)]
pub struct ChannelEvent {
    pub kind: ChannelEventKind,
    pub connection: u32,
    pub pid: Option<u32>,
    pub body: Option<Vec<u8>>,
    pub failure: Option<Failure>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SendOutcome {
    Accepted,
    Busy,
    TooLarge,
    Closed,
}

/// Where a message can go, and only when `outcome` is `Accepted`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SendRoom {
    pub outcome: SendOutcome,
    pub address: i64,
}

pub async fn channel_open() -> Result<ChannelAddress, Failure> {
    channel::open().await
}

/// This codec hands a message over whole instead of byte by byte.
#[frb(sync)]
pub fn channel_events(id: u32, sink: StreamSink<ChannelEvent, DcoCodec>) {
    channel::listen(id, move |event| sink.add(event).is_ok());
}

#[frb(sync)]
pub fn channel_core_started(id: u32, pid: Option<u32>) {
    channel::core_started(id, pid);
}

#[frb(sync)]
pub fn channel_send(id: u32, body: Vec<u8>, urgent: bool) -> SendOutcome {
    channel::send(id, body, urgent)
}

#[frb(sync)]
pub fn channel_consumed(id: u32, bytes: u32) {
    channel::consumed(id, bytes);
}

pub async fn channel_close(id: u32) {
    channel::close(id).await;
}

/// Room for a large message, which the interface fills in place. Whatever was given
/// comes back through [`channel_send_filled`], once.
#[frb(sync)]
pub fn channel_room(id: u32, length: u32) -> SendRoom {
    match channel::room(id, length) {
        Ok(address) => SendRoom {
            outcome: SendOutcome::Accepted,
            address,
        },
        Err(outcome) => SendRoom {
            outcome,
            address: 0,
        },
    }
}

#[frb(sync)]
pub fn channel_send_filled(id: u32, address: i64, length: u32, urgent: bool) -> SendOutcome {
    channel::send_filled(id, address, length, urgent)
}
