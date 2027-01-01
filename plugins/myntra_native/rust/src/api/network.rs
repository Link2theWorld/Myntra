use flutter_rust_bridge::frb;

use crate::frb_generated::StreamSink;
use crate::network;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NetworkPhase {
    Baseline,
    Changed,
    Settled,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum NetworkCause {
    Route,
    Address,
    Link,
    Dns,
    OtherVpn,
    Woke,
    WatchRestarted,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NetworkMoment {
    pub sequence: u32,
    pub phase: NetworkPhase,
    pub causes: Vec<NetworkCause>,
    pub online: bool,
    pub other_vpn: bool,
}

#[frb(sync)]
pub fn network_moments(sink: StreamSink<NetworkMoment>) {
    network::listen(move |moment| sink.add(moment).is_ok());
}

#[frb(sync)]
pub fn network_set_own_tunnel(name: Option<String>) {
    network::set_own_tunnel(name);
}
