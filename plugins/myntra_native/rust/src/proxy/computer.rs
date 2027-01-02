use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream};
use std::sync::{Mutex, Once, PoisonError};
use std::thread;
use std::time::{Duration, Instant};

use super::keeper::Around;
use super::process::Process;
use crate::base::{Failure, FailureKind};

const PAUSE: Duration = Duration::from_millis(20);

/// The processes and ports of this computer.
pub struct Computer {
    me: Process,
    watcher: Option<Process>,
}

/// Goes when Myntra exits by itself. It would open Myntra again otherwise.
static GOES_WITH_US: Mutex<Option<Process>> = Mutex::new(None);

impl Computer {
    pub fn new() -> Result<Self, Failure> {
        Ok(Self {
            me: Process::current()?,
            watcher: None,
        })
    }
}

fn goes_with_us(watcher: Option<Process>) {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        unsafe extern "C" {
            safe fn atexit(work: extern "C" fn()) -> i32;
        }
        if atexit(dismiss_on_exit) != 0 {
            log::error!("the watcher cannot be told of an orderly exit");
        }
    });
    *GOES_WITH_US.lock().unwrap_or_else(PoisonError::into_inner) = watcher;
}

/// Never runs when Myntra crashes or is ended. Another thread may be gone with the lock.
extern "C" fn dismiss_on_exit() {
    if let Ok(mut watcher) = GOES_WITH_US.try_lock()
        && let Some(watcher) = watcher.take()
    {
        watcher.stop();
    }
}

impl Around for Computer {
    fn me(&self) -> Process {
        self.me
    }

    fn is_alive(&mut self, process: &Process) -> bool {
        process.is_alive()
    }

    fn stop(&mut self, process: &Process) {
        process.stop();
    }

    fn watcher(&mut self) -> Option<Process> {
        if let Some(watcher) = self.watcher.take() {
            if watcher.is_alive() {
                self.watcher = Some(watcher);
            } else {
                watcher.stop();
            }
        }
        if self.watcher.is_none() {
            self.watcher = super::start_watcher(&self.me)
                .inspect_err(|failure| log::error!("there is no watcher: {failure}"))
                .ok();
        }
        goes_with_us(self.watcher);
        self.watcher
    }

    fn dismiss_watcher(&mut self) {
        goes_with_us(None);
        if let Some(watcher) = self.watcher.take() {
            watcher.stop();
        }
    }

    fn leave_it_to_the_watcher(&mut self) {
        goes_with_us(None);
    }

    fn answers(&mut self, port: u16, patience: Duration) -> bool {
        let end = Instant::now() + patience;
        loop {
            if connect(Ipv4Addr::LOCALHOST.into(), port).is_ok() {
                return true;
            }
            if Instant::now() >= end {
                return false;
            }
            thread::sleep(PAUSE);
        }
    }

    fn is_silent(&mut self, port: u16, patience: Duration) -> bool {
        let end = Instant::now() + patience;
        loop {
            match has_listener(port) {
                Ok(false) => return true,
                Ok(true) if Instant::now() < end => thread::sleep(PAUSE),
                Ok(true) => return false,
                Err(failure) => {
                    log::warn!("nobody knows who listens at {port}: {failure}");
                    return false;
                }
            }
        }
    }
}

fn connect(address: IpAddr, port: u16) -> io::Result<TcpStream> {
    TcpStream::connect_timeout(&SocketAddr::new(address, port), Duration::from_millis(200))
}

/// Windows tries again for two seconds before it says that nobody is there, but it has
/// a list.
#[cfg(windows)]
fn has_listener(port: u16) -> Result<bool, Failure> {
    let listeners = crate::base::win::tcp_listeners().map_err(|status| {
        Failure::new(FailureKind::Other, "proxy.listeners").with_os_code(status as i32)
    })?;
    Ok(listeners.iter().any(|listener| listener.port == port))
}

#[cfg(unix)]
fn has_listener(port: u16) -> Result<bool, Failure> {
    for address in [
        IpAddr::from(Ipv4Addr::LOCALHOST),
        std::net::Ipv6Addr::LOCALHOST.into(),
    ] {
        match connect(address, port) {
            Ok(_) => return Ok(true),
            Err(error) => match error.raw_os_error() {
                // Refused, or a computer without IPv6.
                Some(
                    libc::ECONNREFUSED
                    | libc::EADDRNOTAVAIL
                    | libc::EAFNOSUPPORT
                    | libc::ENETUNREACH
                    | libc::EHOSTUNREACH,
                ) => {}
                _ => {
                    return Err(
                        Failure::new(FailureKind::Other, "proxy.listeners").with_detail(error)
                    );
                }
            },
        }
    }
    Ok(false)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    #[test]
    fn a_port_is_silent_only_when_nobody_listens_over_either_protocol() {
        let mut computer = Computer::new().unwrap();
        let soon = Duration::from_millis(50);
        for address in ["127.0.0.1:0", "[::1]:0"] {
            let Ok(listener) = TcpListener::bind(address) else {
                continue;
            };
            let port = listener.local_addr().unwrap().port();
            assert!(!computer.is_silent(port, Duration::ZERO), "{address}");
            assert_eq!(computer.answers(port, soon), address.starts_with("127"));
            drop(listener);
            assert!(
                computer.is_silent(port, Duration::from_secs(1)),
                "{address}"
            );
            assert!(!computer.answers(port, soon));
        }
    }

    #[test]
    fn a_port_that_opens_a_little_later_is_waited_for() {
        let port = {
            let listener = TcpListener::bind("127.0.0.1:0").unwrap();
            listener.local_addr().unwrap().port()
        };
        let opening = thread::spawn(move || {
            thread::sleep(Duration::from_millis(150));
            TcpListener::bind(("127.0.0.1", port)).unwrap()
        });
        let mut computer = Computer::new().unwrap();
        assert!(computer.answers(port, Duration::from_secs(5)));
        drop(opening.join().unwrap());
    }
}
