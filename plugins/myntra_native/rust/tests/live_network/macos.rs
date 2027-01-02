use std::fmt::Write as _;
use std::io::{BufRead, BufReader, Read, Write as _};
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
    assert!(tool.wait().expect("it ends").success());
}

/// A service that the system prefers to all others.
fn service(name: &str, card: &str, address: &str, router: Option<&str>, servers: &str) {
    let mut orders = format!(
        "d.init\nd.add Addresses * {address}\nd.add InterfaceName {card}\n\
         d.add OverridePrimary # 1\n"
    );
    if let Some(router) = router {
        writeln!(orders, "d.add Router {router}").expect("text");
    }
    write!(
        orders,
        "set State:/Network/Service/{name}/IPv4\n\
         d.init\nd.add ServerAddresses * {servers}\nset State:/Network/Service/{name}/DNS\n"
    )
    .expect("text");
    store(&orders);
}

fn no_service(name: &str) {
    store(&format!(
        "remove State:/Network/Service/{name}/IPv4\nremove State:/Network/Service/{name}/DNS\n"
    ));
}

fn home() {
    service("home", "feth0", "10.77.0.2", Some("10.77.0.1"), "10.77.0.1");
}

fn cafe() {
    service("cafe", "feth2", "10.77.0.3", Some("10.77.0.1"), "10.77.0.1");
}

fn another_way_out() {
    let ear = Ear::listen();
    ear.change("to home", home)
        .has(Route)
        .online(true)
        .other_vpn(false)
        .is_prompt();
    ear.change("to cafe, where the router has the same address", || {
        store("remove State:/Network/Service/home/IPv4\nremove State:/Network/Service/home/DNS\n");
        cafe();
    })
    .has(Route)
    .online(true);
    ear.change("as at first", || no_service("cafe"))
        .has(Route)
        .online(true)
        .is_prompt();
}

fn the_cable() {
    let ear = Ear::listen();
    let service = run("networksetup", &["-listnetworkserviceorder"]);
    let service = service
        .lines()
        .find_map(|line| line.strip_prefix("(1) "))
        .expect("a service");
    let turn = |on: &str| {
        run(
            "sudo",
            &["networksetup", "-setnetworkserviceenabled", service, on],
        )
    };
    ear.change("the service off", || {
        turn("off");
    })
    .has(Link)
    .online(false)
    .is_prompt();
    ear.change("the service on", || {
        turn("on");
        wait_for_the_way_out();
    })
    .has(Link)
    .online(true);
    for _ in 0..2 {
        let (_, told) = ear.hear(|| {
            sh("ifconfig en0 down; ifconfig en0 up");
            wait_for_the_way_out();
        });
        println!("  out and in again at once: {told:?}");
    }
    let (_, told) = ear.hear(|| {
        sh("ifconfig en0 down; sleep 3; ifconfig en0 up");
        wait_for_the_way_out();
    });
    println!("  out and in again: {told:?}");
}

fn wait_for_the_way_out() {
    let end = Instant::now() + PATIENCE;
    while crate::way_out().is_none() && Instant::now() < end {
        thread::sleep(Duration::from_millis(20));
    }
}

fn addresses() {
    home();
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
    no_service("home");
    thread::sleep(crate::SILENCE);
    let ear = Ear::listen();
    ear.silence("for longer", || store("n.add x\n--renew en0\n"));
    let (_, told) = ear.hear(|| {
        let output = Command::new("sudo")
            .args(["scutil", "--renew", "en0"])
            .output()
            .expect("the tool starts");
        println!("  {output:?}");
        thread::sleep(Duration::from_secs(3));
    });
    println!("  renewed: {told:?}");
}

fn servers_for_names() {
    home();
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
    no_service("home");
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
            store(
                "d.init\nd.add ServerAddresses * 10.117.0.2\nd.add SupplementalMatchDomains * \"\"\n\
                 set State:/Network/Service/own/DNS\n",
            );
            thread::sleep(Duration::from_secs(3));
        });
        ear.silence("disconnected", || {
            drop(tunnel.take());
            thread::sleep(Duration::from_millis(200));
            no_service("own");
        });
    }
    let mut tunnel = None;
    ear.silence("connected as the system does it", || {
        tunnel = Some(Tunnel::open(88, 0, ""));
        service("own", "utun88", "10.117.0.1", None, "10.117.0.2");
    });
    ear.change("another way out below it", || {
        service("home", "feth0", "10.77.0.2", Some("10.77.0.1"), "10.77.0.1");
        drop(tunnel.take());
        no_service("own");
    });
    ear.change("and back", || no_service("home"));
    ear.silence("its name is gone", || network::set_own_tunnel(None));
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
        tunnel = Some(Tunnel::open(9, 0, ""));
        service("office", "utun9", "10.117.0.1", None, "10.117.0.2");
    })
    .has(OtherVpn)
    .online(true)
    .other_vpn(true);
    ear.change("gone", || {
        drop(tunnel.take());
        no_service("office");
    })
    .has(OtherVpn)
    .online(true)
    .other_vpn(false);
    ear.silence("one for a company only", || {
        drop(Tunnel::open(9, 100, "10.20.0.0/16"));
    });
}

fn the_store_starts_over() {
    let ear = Ear::listen();
    let server = || run("pgrep", &["-x", "configd"]);
    let before = server();
    let (_, told) = ear.hear(|| {
        sh("killall configd; sleep 3");
    });
    println!("  {before} became {}: {told:?}", server());
    assert_ne!(before, server());
    ear.change("to home", home).has(Route).online(true);
    ear.change("as at first", || no_service("home")).has(Route);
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
