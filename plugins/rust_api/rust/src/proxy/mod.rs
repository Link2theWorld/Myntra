#[cfg(any(target_os = "linux", target_os = "macos", test))]
mod command;
#[cfg(any(target_os = "linux", all(test, unix)))]
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
mod linux;
#[cfg(any(target_os = "macos", test))]
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
mod macos;
#[cfg(any(target_os = "linux", target_os = "macos", windows))]
mod pac;
#[cfg(windows)]
mod windows;
#[cfg(any(windows, test))]
mod wininet;

use std::sync::{Mutex, MutexGuard};

pub use crate::api::proxy::SystemProxyHold as Hold;

const PROXY_HOST: &str = "127.0.0.1";

/// What a start set, as far as the system says it back.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(
    not(any(target_os = "linux", target_os = "macos", windows, test)),
    allow(dead_code)
)]
pub struct Point {
    port: u16,
    pac_url: Option<String>,
}

static POINT: Mutex<Option<Point>> = Mutex::new(None);

fn point() -> MutexGuard<'static, Option<Point>> {
    POINT
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// WinINet's entry for hosts without a dot, kept in a list that may come from
/// Windows; networksetup and the Linux settings would take it for a host.
#[cfg(any(target_os = "linux", target_os = "macos", test))]
fn without_wininet_local(bypass_domain: &[String]) -> Vec<&str> {
    bypass_domain
        .iter()
        .map(String::as_str)
        .filter(|domain| domain.trim() != "<local>")
        .collect()
}
const PAC_PATH: &str = "/flclash.pac";
const PAC_PORT_PLACEHOLDER: &str = "%mixed-port%";

/// What the system proxy points at: the mixed port itself, or a PAC script
/// served from this process. Where both can be set, a program that finds no
/// script, as after a crash, takes the port and is refused there.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Target<'a> {
    Manual {
        port: u16,
        bypass_domain: &'a [String],
    },
    Pac {
        url: String,
        #[cfg_attr(target_os = "linux", allow(dead_code))]
        port: u16,
        #[cfg_attr(target_os = "linux", allow(dead_code))]
        bypass_domain: &'a [String],
    },
}

pub fn start(port: u32, bypass_domain: &[String], pac_script: Option<&str>) -> bool {
    let port = match u16::try_from(port) {
        Ok(port) if port != 0 => port,
        _ => return false,
    };
    let target = match pac_script {
        None => Target::Manual {
            port,
            bypass_domain,
        },
        Some(script) => {
            let script = script.replace(PAC_PORT_PLACEHOLDER, &port.to_string());
            match platform::serve_pac(script) {
                Some(url) => Target::Pac {
                    url,
                    port,
                    bypass_domain,
                },
                None => return false,
            }
        }
    };
    *point() = Some(Point {
        port,
        pac_url: match &target {
            Target::Manual { .. } => None,
            Target::Pac { url, .. } => Some(url.clone()),
        },
    });
    let started = platform::start(&target);
    // Not before, while the system may still send programs to the script.
    if pac_script.is_none() {
        platform::stop_pac();
    }
    started
}

pub fn stop() -> bool {
    *point() = None;
    let stopped = platform::stop();
    platform::stop_pac();
    stopped
}

pub fn hold() -> Hold {
    let set = point().clone();
    set.map_or(Hold::Unknown, |point| platform::hold(&point))
}

#[cfg(any(target_os = "linux", target_os = "macos", windows))]
mod platform {
    #[cfg(target_os = "linux")]
    pub use super::linux::{hold, start, stop};
    #[cfg(target_os = "macos")]
    pub use super::macos::{hold, start, stop};
    pub use super::pac::{serve as serve_pac, stop as stop_pac};
    #[cfg(windows)]
    pub use super::windows::{hold, start, stop};
}

#[cfg(not(any(target_os = "linux", target_os = "macos", windows)))]
mod platform {
    pub fn serve_pac(_script: String) -> Option<String> {
        None
    }

    pub fn stop_pac() {}

    pub fn start(_target: &super::Target) -> bool {
        false
    }

    pub fn stop() -> bool {
        false
    }

    pub fn hold(_point: &super::Point) -> super::Hold {
        super::Hold::Unknown
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn rejects_ports_outside_the_tcp_port_range() {
        assert!(!super::start(0, &[], None));
        assert!(!super::start(65536, &[], None));
        assert!(!super::start(0, &[], Some("")));
    }
}
