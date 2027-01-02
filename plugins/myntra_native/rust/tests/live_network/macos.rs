use std::io::{BufRead, BufReader, Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use myntra_native::api::network::NetworkCause::{Address, Dns, Link, OtherVpn, Route, Woke};
use myntra_native::network;
use objc2_app_kit::{
    NSWorkspace, NSWorkspaceDidWakeNotification, NSWorkspaceWillSleepNotification,
};

use crate::support::Check;
use crate::{Ear, NOTHING, PATIENCE, busy, patiently, run};

pub const CHECKS: &[Check] = &[
    ("how it is comes first", || {
        Box::pin(patiently(crate::how_it_is_comes_first))
    }),
    ("another way out", || Box::pin(patiently(another_way_out))),
    ("the cable", || Box::pin(patiently(the_cable))),
    ("addresses", || Box::pin(patiently(addresses))),
    ("servers for names", || {
        Box::pin(patiently(servers_for_names))
    }),
    ("what does not lead out", || {
        Box::pin(patiently(what_does_not_lead_out))
    }),
    ("our own vpn", || Box::pin(patiently(our_own_vpn))),
    ("another vpn", || Box::pin(patiently(another_vpn))),
    ("the store starts over", || {
        Box::pin(patiently(the_store_starts_over))
    }),
    ("waking up", || Box::pin(patiently(waking_up))),
    NOTHING,
];

/// This program once more as root, with a tunnel for as long as somebody writes to it.
const TUNNEL: &str = "--tunnel";

fn sh(script: &str) -> String {
    run("sudo", &["--non-interactive", "sh", "-ec", script])
}

pub fn prepare() {
    sh("for card in feth0 feth2; do ifconfig $card create; done
        for card in feth1 feth3; do ifconfig $card create up; done
        ifconfig feth0 peer feth1
        ifconfig feth2 peer feth3
        ifconfig feth0 10.77.0.2/24 up
        ifconfig feth2 10.77.0.3/24 up");
    thread::sleep(Duration::from_secs(2));
}

fn store(orders: &str) {
    let mut tool = Command::new("sudo")
        .args(["--non-interactive", "scutil"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .spawn()
        .expect("the tool starts");
    let mut input = tool.stdin.take().expect("a way in");
    input.write_all(orders.as_bytes()).expect("it listens");
    drop(input);
    let status = tool.wait().expect("it ends");
    assert!(status.success() || thread::panicking());
}

/// A way out that the system prefers to all others, for as long as this is.
struct Service(&'static str);

impl Service {
    fn new(name: &'static str, card: &str, address: &str, router: &str, servers: &str) -> Self {
        store(&format!(
            "d.init
             d.add Addresses * {address}
             d.add InterfaceName {card}
             d.add Router {router}
             d.add OverridePrimary # 1
             set State:/Network/Service/{name}/IPv4
             d.init
             d.add ServerAddresses * {servers}
             set State:/Network/Service/{name}/DNS
"
        ));
        Self(name)
    }

    fn home() -> Self {
        Self::new("home", "feth0", "10.77.0.2", "10.77.0.1", "10.77.0.1")
    }

    fn cafe() -> Self {
        Self::new("cafe", "feth2", "10.77.0.3", "10.77.0.1", "10.77.0.1")
    }

    /// As those do it who ask the system to send everything through their tunnel.
    fn tunnel(name: &'static str, card: &str) -> Self {
        Self::new(name, card, "10.117.0.1", "10.117.0.1", "10.117.0.2")
    }
}

impl Drop for Service {
    fn drop(&mut self) {
        let name = self.0;
        store(&format!(
            "remove State:/Network/Service/{name}/IPv4
             remove State:/Network/Service/{name}/DNS
"
        ));
    }
}

fn state() -> String {
    run(
        "sh",
        &[
            "-c",
            "printf 'show State:/Network/Global/IPv4\nshow State:/Network/Global/DNS\nshow State:/Network/Interface/utun88/IPv4\nshow State:/Network/Interface/utun9/IPv4\n' | scutil; netstat -rnf inet | grep -E 'default|utun'",
        ],
    )
}

fn another_way_out() {
    let ear = Ear::listen();
    let mut service = None;
    ear.change("to home", || service = Some(Service::home()))
        .has(Route)
        .online(true)
        .other_vpn(false)
        .is_prompt();
    ear.change("to cafe, where the router has the same address", || {
        drop(service.take());
        service = Some(Service::cafe());
    })
    .has(Route)
    .online(true);
    ear.change("as at first", || drop(service.take()))
        .has(Route)
        .online(true)
        .is_prompt();
}

fn the_cable() {
    let ear = Ear::listen();
    let services = run("networksetup", &["-listnetworkserviceorder"]);
    let service = services
        .lines()
        .find_map(|line| line.strip_prefix("(1) "))
        .expect("a service");
    for (name, on, off) in [
        (
            "service",
            format!("networksetup -setnetworkserviceenabled '{service}' on"),
            format!("networksetup -setnetworkserviceenabled '{service}' off"),
        ),
        ("card", "ifconfig en0 up".into(), "ifconfig en0 down".into()),
    ] {
        ear.change(&format!("the {name} off"), || {
            sh(&off);
        })
        .has(Link)
        .online(false)
        .is_prompt();
        ear.change(&format!("the {name} on"), || {
            sh(&on);
            wait_for_the_way_out();
        })
        .has(Link)
        .online(true);
    }
}

fn wait_for_the_way_out() {
    let end = Instant::now() + PATIENCE;
    while crate::way_out().is_none() && Instant::now() < end {
        thread::sleep(Duration::from_millis(20));
    }
}

fn addresses() {
    let _home = Service::home();
    let ear = Ear::listen();
    ear.change("one more", || {
        sh("ifconfig feth0 alias 10.77.0.99/24");
    })
    .is(&[Address])
    .online(true)
    .is_prompt();
    ear.change("one less", || {
        sh("ifconfig feth0 -alias 10.77.0.99");
    })
    .is(&[Address])
    .online(true)
    .is_prompt();
}

fn servers_for_names() {
    let _home = Service::home();
    let ear = Ear::listen();
    let set = |servers: &str| {
        store(&format!(
            "d.init\nd.add ServerAddresses * {servers}\nset State:/Network/Service/home/DNS\n"
        ));
    };
    ear.change("others", || set("9.9.9.9 1.1.1.1"))
        .is(&[Dns])
        .online(true)
        .is_prompt();
    ear.silence("the same once more", || set("9.9.9.9 1.1.1.1"));
    ear.change("as before", || set("10.77.0.1")).is(&[Dns]);
}

fn what_does_not_lead_out() {
    let ear = Ear::listen();
    let before = busy();
    ear.silence("50 containers come and go", || {
        sh("for number in $(seq 20 69); do
              ifconfig feth$number create
              ifconfig feth$number 10.9.$number.1/24 up
            done
            for number in $(seq 20 69); do ifconfig feth$number destroy; done");
    });
    println!("  which took {:?} of a processor", busy() - before);
}

struct Tunnel(Child);

impl Tunnel {
    /// Its routes come `pause` milliseconds after its address.
    fn open(unit: u32, pause: u64, routes: &str) -> Self {
        let mut child = Command::new("sudo")
            .arg("--non-interactive")
            .arg(std::env::current_exe().expect("this program"))
            .args([TUNNEL, &unit.to_string(), &pause.to_string(), routes])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("this program once more");
        let output = child.stdout.as_mut().expect("a way out");
        let mut line = String::new();
        BufReader::new(output).read_line(&mut line).expect("a word");
        assert_eq!(line.trim(), "routed");
        Self(child)
    }
}

impl Drop for Tunnel {
    fn drop(&mut self) {
        drop(self.0.stdin.take());
        let _ = self.0.wait();
    }
}

pub fn is_the_tunnel() -> bool {
    let arguments: Vec<_> = std::env::args().collect();
    let arguments: Vec<_> = arguments.iter().map(String::as_str).collect();
    let [_, TUNNEL, unit, pause, routes] = arguments[..] else {
        return false;
    };
    let _tunnel = tunnel(unit.parse().expect("a number"));
    run(
        "ifconfig",
        &[
            &format!("utun{unit}"),
            "10.117.0.1",
            "10.117.0.2",
            "netmask",
            "255.255.255.252",
            "up",
        ],
    );
    thread::sleep(Duration::from_millis(pause.parse().expect("a number")));
    for route in routes.split_whitespace() {
        run(
            "route",
            &[
                "-n",
                "add",
                "-net",
                route,
                "-interface",
                &format!("utun{unit}"),
            ],
        );
    }
    println!("routed");
    let _ = std::io::stdin().read(&mut [0]);
    true
}

fn tunnel(unit: u32) -> OwnedFd {
    let check = |status: libc::c_int| {
        assert!(status >= 0, "{}", std::io::Error::last_os_error());
        status
    };
    // SAFETY: has no preconditions.
    let socket = unsafe { libc::socket(libc::PF_SYSTEM, libc::SOCK_DGRAM, libc::SYSPROTO_CONTROL) };
    // SAFETY: it was just opened, and nobody else knows it.
    let socket = unsafe { OwnedFd::from_raw_fd(check(socket)) };
    // SAFETY: a structure of numbers may be all zeros.
    let mut wanted: libc::ctl_info = unsafe { std::mem::zeroed() };
    for (to, from) in wanted
        .ctl_name
        .iter_mut()
        .zip(b"com.apple.net.utun_control")
    {
        *to = *from as libc::c_char;
    }
    // SAFETY: the handle is open, and the structure is the one that this takes.
    check(unsafe { libc::ioctl(socket.as_raw_fd(), libc::CTLIOCGINFO, &raw mut wanted) });
    let address = libc::sockaddr_ctl {
        sc_len: size_of::<libc::sockaddr_ctl>() as libc::c_uchar,
        sc_family: libc::AF_SYSTEM as libc::c_uchar,
        ss_sysaddr: libc::AF_SYS_CONTROL as u16,
        sc_id: wanted.ctl_id,
        sc_unit: unit + 1,
        sc_reserved: [0; 5],
    };
    // SAFETY: the address outlives the call, and its size is given.
    check(unsafe {
        libc::connect(
            socket.as_raw_fd(),
            (&raw const address).cast(),
            size_of::<libc::sockaddr_ctl>() as libc::socklen_t,
        )
    });
    socket
}

const HALVES: &str = "0.0.0.0/1 128.0.0.0/1";

fn our_own_vpn() {
    network::set_own_tunnel(Some("utun88".to_owned()));
    let ear = Ear::listen();
    for pause in [100, 800] {
        let mut tunnel = None;
        ear.silence("connected", || {
            tunnel = Some(Tunnel::open(88, pause, HALVES));
            thread::sleep(Duration::from_secs(3));
        });
        println!("{}", state());
        ear.silence("with a server of its own", || {
            store(
                "d.init\nd.add ServerAddresses * 10.117.0.2\nd.add SearchOrder # 1\n\
                 set State:/Network/Service/own/DNS\n",
            );
        });
        println!("{}", state());
        ear.silence("disconnected", || {
            drop(tunnel.take());
            thread::sleep(Duration::from_millis(200));
            store("remove State:/Network/Service/own/DNS\n");
        });
    }
    let mut tunnel = None;
    ear.silence("connected as the system does it", || {
        let card = Tunnel::open(88, 0, "");
        tunnel = Some((Service::tunnel("own", "utun88"), card));
    });
    println!("{}", state());
    ear.silence("its name is gone before it is", || {
        network::set_own_tunnel(None);
    });
    ear.silence("disconnected", || drop(tunnel.take()));
}

fn another_vpn() {
    let ear = Ear::listen();
    for pause in [0, 100, 800, 2500] {
        let mut tunnel = None;
        ear.change(&format!("with routes after {pause} ms"), || {
            tunnel = Some(Tunnel::open(9, pause, HALVES));
        })
        .is(&[OtherVpn])
        .online(true)
        .other_vpn(true);
        ear.change("gone", || drop(tunnel.take()))
            .is(&[OtherVpn])
            .online(true)
            .other_vpn(false);
    }
    let mut tunnel = None;
    ear.change("as the system does it", || {
        let card = Tunnel::open(9, 0, "");
        tunnel = Some((Service::tunnel("office", "utun9"), card));
    })
    .has(OtherVpn)
    .online(true)
    .other_vpn(true);
    println!("{}", state());
    ear.change("gone", || drop(tunnel.take()))
        .has(OtherVpn)
        .online(true)
        .other_vpn(false);
    ear.silence("one for a company only", || {
        drop(Tunnel::open(9, 100, "10.20.0.0/16"));
    });
}

fn the_store_starts_over() {
    let ear = Ear::listen();
    let server = || {
        let listed = Command::new("pgrep").args(["-x", "configd"]).output();
        String::from_utf8(listed.expect("the tool starts").stdout).expect("a number")
    };
    let before = server();
    let (_, told) = ear.hear(|| {
        sh("killall -9 configd");
        let end = Instant::now() + PATIENCE;
        while [before.as_str(), ""].contains(&server().as_str()) && Instant::now() < end {
            thread::sleep(Duration::from_millis(50));
        }
    });
    println!("  {before} became {}: {told:?}", server());
    thread::sleep(Duration::from_secs(5));
    assert_ne!(before, server());
    let ear = Ear::listen();
    let mut service = None;
    ear.change("to home", || service = Some(Service::home()))
        .has(Route)
        .online(true);
    ear.change("as at first", || drop(service.take()))
        .has(Route);
}

fn waking_up() {
    let ear = Ear::listen();
    let say = |name: &objc2_foundation::NSNotificationName| {
        // SAFETY: nobody gets an object with it.
        unsafe {
            NSWorkspace::sharedWorkspace()
                .notificationCenter()
                .postNotificationName_object(name, None);
        }
    };
    // SAFETY: both are constants of AppKit.
    let (sleeps, woke) = unsafe {
        (
            NSWorkspaceWillSleepNotification,
            NSWorkspaceDidWakeNotification,
        )
    };
    ear.silence("going to sleep", || say(sleeps));
    ear.change("waking up", || say(woke))
        .is(&[Woke])
        .online(true)
        .is_prompt();
}
