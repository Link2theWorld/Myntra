pub(crate) mod env;
#[cfg(any(windows, test))]
pub(crate) mod hardware;
pub(crate) mod hosts;
#[cfg(any(windows, test))]
pub(crate) mod network;
#[cfg(any(windows, test))]
pub(crate) mod ports;
#[cfg(any(target_os = "macos", test))]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
mod remote;
#[cfg(any(windows, test))]
pub(crate) mod security;
#[cfg(any(windows, target_os = "macos", test))]
#[cfg_attr(not(any(windows, target_os = "macos")), allow(dead_code))]
pub(crate) mod software;
#[cfg(unix)]
mod unix;
#[cfg(any(target_os = "macos", test))]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
mod vpn;
#[cfg(windows)]
mod windows;

use crate::api::diagnostics::{HostDiagnostics, SessionActivity};

pub(crate) fn empty_host_diagnostics() -> HostDiagnostics {
    HostDiagnostics {
        hosts_overrides: Vec::new(),
        listening_ports: Vec::new(),
        env_flags: Vec::new(),
        chinese_dns_servers: Vec::new(),
        extra_virtual_adapters: Vec::new(),
        ntp: None,
        remote_access: None,
        security: None,
        hardware: None,
        software: None,
    }
}

pub(crate) fn empty_session_activity() -> SessionActivity {
    SessionActivity {
        idle_ms: None,
        uptime_ms: None,
        is_screen_locked: false,
        is_remote_session: false,
        on_battery: None,
    }
}

#[cfg_attr(unix, allow(unused_variables))]
pub async fn read_host_diagnostics(own_adapter: Option<String>) -> HostDiagnostics {
    #[cfg(windows)]
    {
        windows::read_host_diagnostics(own_adapter).await
    }
    #[cfg(unix)]
    {
        unix::read_host_diagnostics().await
    }
}

pub async fn read_session_activity() -> SessionActivity {
    #[cfg(windows)]
    {
        windows::read_session_activity().await
    }
    #[cfg(not(windows))]
    {
        empty_session_activity()
    }
}

pub async fn remove_user_env_vars(names: Vec<String>) -> Result<Vec<String>, String> {
    #[cfg(windows)]
    {
        windows::remove_user_env_vars(names).await
    }
    #[cfg(not(windows))]
    {
        let _ = names;
        Err("Removing user environment variables is only supported on Windows".to_string())
    }
}
