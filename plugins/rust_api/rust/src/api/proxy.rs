/// Where programs go now, next to where the last start sent them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemProxyHold {
    Kept,
    /// A network has come up since that nothing was set for.
    Joined,
    Lost,
    Unknown,
}

pub fn start_system_proxy(
    port: u32,
    bypass_domain: Vec<String>,
    pac_script: Option<String>,
) -> bool {
    crate::proxy::start(port, &bypass_domain, pac_script.as_deref())
}

pub fn stop_system_proxy() -> bool {
    crate::proxy::stop()
}

pub fn system_proxy_hold() -> SystemProxyHold {
    crate::proxy::hold()
}
