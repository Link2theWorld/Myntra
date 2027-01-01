use crate::api::network::NetworkMoment;

pub fn listen(_sink: impl Fn(NetworkMoment) -> bool + Send + 'static) {}

pub fn set_own_tunnel(_name: Option<String>) {}

/// From `wiring`, when another block noticed the computer wake up.
pub fn woke() {}
