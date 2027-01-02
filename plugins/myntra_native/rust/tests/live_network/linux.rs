use std::fs::File;
use std::os::fd::AsRawFd;
use std::os::unix::process::CommandExt;
use std::process::Command;
use std::thread;
use std::time::Duration;

use myntra_native::api::network::NetworkCause::{
    Address, Dns, Link, OtherVpn, Route, WatchRestarted, Woke,
};
use myntra_native::base::background::block_on;
use myntra_native::network;

use crate::support::Check;
use crate::{Ear, NOTHING, busy, patiently, run};

/// Set for this program once more, as root and in a network where nothing else is.
const INSIDE: &str = "NETWORK_INSIDE";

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
    ("more news than there is room for", || {
        Box::pin(patiently(more_news_than_room))
    }),
    ("the watch breaks off", || {
        Box::pin(patiently(the_watch_breaks_off))
    }),
    ("waking up", || Box::pin(patiently(waking_up))),
    NOTHING,
];

fn sh(script: &str) -> String {
    run("sh", &["-ec", script])
}

/// A card that leads to a program, and is there for as long as this is.
struct Tunnel(#[expect(dead_code, reason = "held open")] File);

impl Tunnel {
    fn open(name: &str) -> Self {
        let file = File::options()
            .read(true)
            .write(true)
            .open("/dev/net/tun")
            .expect("the tunnels of the kernel");
        // SAFETY: a structure of numbers may be all zeros.
        let mut wanted: libc::ifreq = unsafe { std::mem::zeroed() };
        for (to, from) in wanted.ifr_name.iter_mut().zip(name.bytes()) {
            *to = from as libc::c_char;
        }
        wanted.ifr_ifru.ifru_flags = (libc::IFF_TUN | libc::IFF_NO_PI) as libc::c_short;
        // SAFETY: the handle is open, and the structure is the one that this takes.
        let status = unsafe { libc::ioctl(file.as_raw_fd(), libc::TUNSETIFF, &raw mut wanted) };
        assert_eq!(status, 0, "{}", std::io::Error::last_os_error());
        Self(file)
    }
}

pub fn prepare() {
    if std::env::var_os(INSIDE).is_none() {
        let program = std::env::current_exe().expect("this program");
        let kept = [
            "GITHUB_ACTIONS",
            "NETWORK_QUIET",
            "DISPLAY",
            "XAUTHORITY",
            "GDK_BACKEND",
        ];
        let kept = kept.map(|name| Some(format!("{name}={}", std::env::var(name).ok()?)));
        let error = Command::new("sudo")
            .args(["--non-interactive", "env"])
            .arg(format!("{INSIDE}=1"))
            .args(kept.into_iter().flatten())
            .args(["unshare", "--net", "--mount", "dbus-run-session", "--"])
            .arg(program)
            .args(std::env::args_os().skip(1))
            .exec();
        panic!("cannot start over as root: {error}");
    }
    let bus = std::env::var("DBUS_SESSION_BUS_ADDRESS").expect("a bus of our own");
    // SAFETY: nothing else runs yet.
    unsafe { std::env::set_var("DBUS_SYSTEM_BUS_ADDRESS", bus) };
    sh("
        ip link set lo up
        mount -t tmpfs none /run/systemd/resolve
        echo 'nameserver 127.0.0.53' > /run/systemd/resolve/stub-resolv.conf
        echo 'nameserver 192.168.1.1' > /run/systemd/resolve/resolv.conf
        mount --bind /run/systemd/resolve/stub-resolv.conf /etc/resolv.conf
        for card in home cafe; do
          ip link add $card type veth peer name $card-far
          ip link set $card-far up
          ip link set $card up
        done
        ip address add 192.168.1.20/24 dev home
        ip address add 2001:db8:1::20/64 dev home nodad
        ip address add 10.0.0.7/24 dev cafe
        ip address add 2001:db8:2::7/64 dev cafe nodad
        ip route add default via 192.168.1.1 dev home metric 100
        ip -6 route add default via fe80::1 dev home metric 100
        ip -6 route add unreachable default dev lo metric 4294967295
    ");
    // Until the kernel has made up its mind about the addresses.
    thread::sleep(Duration::from_secs(3));
}

fn another_way_out() {
    let ear = Ear::listen();
    for (card, router) in [("cafe", "10.0.0.1"), ("home", "192.168.1.1")] {
        let batch = format!(
            "ip route replace default via {router} dev {card} metric 100
             ip -6 route del default metric 100
             ip -6 route add default via fe80::1 dev {card} metric 100"
        );
        ear.change(&format!("to {card}"), || {
            sh(&batch);
        })
        .is(&[Route])
        .online(true)
        .is_prompt();
    }
    ear.change("a cheaper way", || {
        sh("ip route add default via 10.0.0.1 dev cafe metric 50");
    })
    .is(&[Route])
    .is_prompt();
    ear.change("and back", || {
        sh("ip route del default via 10.0.0.1 dev cafe metric 50");
    })
    .is(&[Route])
    .is_prompt();
    ear.silence("a dearer way", || {
        sh("ip route add default via 10.0.0.1 dev cafe metric 600
            ip route del default via 10.0.0.1 dev cafe metric 600");
    });
}

fn the_cable() {
    let ear = Ear::listen();
    ear.change("out", || {
        sh("ip link set home-far down");
    })
    .has(Link)
    .online(false)
    .is_prompt();
    ear.change("in", || {
        sh("ip link set home-far up");
    })
    .has(Link)
    .online(true)
    .is_prompt();
    ear.change("out and in again at once", || {
        sh("ip link set home-far down; ip link set home-far up");
    })
    .has(Link)
    .online(true)
    .is_prompt();
    ear.silence("of a card that is not in use", || {
        sh("ip link set cafe-far down; ip link set cafe-far up");
    });
}

fn addresses() {
    let ear = Ear::listen();
    for address in ["192.168.1.99/24", "2001:db8:1::99/64"] {
        ear.change(&format!("{address} added"), || {
            sh(&format!("ip address add {address} dev home nodad"));
        })
        .is(&[Address])
        .online(true)
        .is_prompt();
        ear.silence(&format!("{address} for longer"), || {
            sh(&format!(
                "ip address change {address} dev home valid_lft 9000 preferred_lft 8000"
            ));
        });
        ear.change(&format!("{address} removed"), || {
            sh(&format!("ip address del {address} dev home"));
        })
        .is(&[Address])
        .online(true)
        .is_prompt();
    }
}

fn servers_for_names() {
    let ear = Ear::listen();
    let write = |servers: &str| {
        sh(&format!(
            "cd /run/systemd/resolve
             for server in {servers}; do echo nameserver $server; done > new
             mv new resolv.conf"
        ));
    };
    ear.change("others", || write("9.9.9.9 1.1.1.1"))
        .is(&[Dns])
        .online(true)
        .is_prompt();
    ear.silence("the same once more", || write("9.9.9.9 1.1.1.1"));
    ear.silence("another file in the folder", || {
        sh("echo x > /run/systemd/resolve/other");
    });
    ear.change("as before", || write("192.168.1.1")).is(&[Dns]);
}

fn what_does_not_lead_out() {
    let ear = Ear::listen();
    sh("ip link add docker type bridge
        ip address add 172.17.0.1/16 dev docker
        ip link set docker up");
    let before = busy();
    ear.silence("50 containers come and go", || {
        thread::scope(|scope| {
            for number in 0..50 {
                scope.spawn(move || {
                    sh(&format!(
                        "ip link add c{number} type veth peer name d{number}
                         ip link set c{number} master docker
                         ip link set c{number} up
                         ip link set d{number} up
                         ip address add 172.17.1.{number}/16 dev d{number}
                         ip route add 10.9.{number}.0/24 dev d{number}
                         ip link del c{number}"
                    ));
                });
            }
        });
    });
    println!("  which took {:?} of a processor", busy() - before);
    ear.silence("a table that nobody looks at", || {
        sh("ip route add default via 10.0.0.1 dev cafe table 77
            ip route flush table 77");
    });
    sh("ip link del docker");
}

/// As the Core does it: a table of its own, its routes before the others, and its server.
fn our_own_vpn() {
    let connect = || {
        let tunnel = Tunnel::open("myntra0");
        sh("ip address add 10.117.0.1/30 dev myntra0
            ip link set myntra0 up
            ip route add default dev myntra0 table 2022
            ip rule add pref 9000 lookup 2022
            ip route add 0.0.0.0/1 dev myntra0
            ip route add 128.0.0.0/1 dev myntra0
            cd /run/systemd/resolve
            printf 'nameserver 10.117.0.2\nnameserver 192.168.1.1\n' > new
            mv new resolv.conf");
        assert!(sh("ip link show myntra0").contains("LOWER_UP"));
        Some(tunnel)
    };
    let disconnect = |tunnel: &mut Option<Tunnel>| {
        sh("ip rule del pref 9000");
        *tunnel = None;
        sh("sleep 0.2
            cd /run/systemd/resolve
            echo 'nameserver 192.168.1.1' > new
            mv new resolv.conf");
    };
    let mut tunnel = None;
    network::set_own_tunnel(Some("myntra0".to_owned()));
    let ear = Ear::listen();
    ear.silence("connected", || tunnel = connect());
    for (card, router) in [("cafe", "10.0.0.1"), ("home", "192.168.1.1")] {
        ear.change(&format!("to {card} below it"), || {
            sh(&format!(
                "ip route replace default via {router} dev {card} metric 100"
            ));
        })
        .is(&[Route])
        .online(true)
        .other_vpn(false);
    }
    ear.silence("its name is gone before it is", || {
        network::set_own_tunnel(None);
    });
    ear.silence("disconnected", || disconnect(&mut tunnel));
    // Without its name it is a VPN like any other.
    ear.change("the same from somebody else", || tunnel = connect())
        .has(OtherVpn)
        .other_vpn(true);
    ear.change("gone", || disconnect(&mut tunnel))
        .has(OtherVpn)
        .other_vpn(false);
}

fn another_vpn() {
    let ear = Ear::listen();
    for (name, routes) in [
        ("with halves", "0.0.0.0/1 128.0.0.0/1"),
        ("with a cheaper way", "default"),
        ("with a table of its own", "default"),
    ] {
        let rest = if name.contains("table") {
            "table 51820"
        } else {
            "metric 1"
        };
        for program in [true, false] {
            let mut tunnel = None;
            ear.change(&format!("{name}, of a program: {program}"), || {
                if program {
                    tunnel = Some(Tunnel::open("tun9"));
                } else {
                    sh("ip link add tun9 type wireguard");
                }
                sh(&format!(
                    "ip address add 10.8.0.2/24 dev tun9
                     ip link set tun9 up
                     for route in {routes}; do ip route add $route dev tun9 {rest}; done"
                ));
            })
            .has(OtherVpn)
            .online(true)
            .other_vpn(true);
            ear.change("gone", || match tunnel.take() {
                Some(tunnel) => drop(tunnel),
                None => drop(sh("ip link del tun9")),
            })
            .has(OtherVpn)
            .online(true)
            .other_vpn(false);
        }
    }
    ear.silence("one for a company only", || {
        let _tunnel = Tunnel::open("tun9");
        sh("ip address add 10.8.0.2/24 dev tun9
            ip link set tun9 up
            ip route add 10.20.0.0/16 dev tun9");
        thread::sleep(Duration::from_millis(200));
    });
}

/// The sockets of this program that hear news from the kernel, and what each has lost.
fn news() -> Vec<(i32, u64)> {
    let listed = std::fs::read_to_string("/proc/self/net/netlink").expect("the sockets");
    let mut found = Vec::new();
    for entry in std::fs::read_dir("/proc/self/fd")
        .expect("our handles")
        .flatten()
    {
        let link = std::fs::read_link(entry.path()).unwrap_or_default();
        let link = link.to_string_lossy();
        let Some(inode) = link
            .strip_prefix("socket:[")
            .and_then(|link| link.strip_suffix(']'))
        else {
            continue;
        };
        for line in listed.lines().skip(1) {
            let columns: Vec<_> = line.split_whitespace().collect();
            if columns[9] == inode && columns[3] != "00000000" {
                let handle = entry.file_name().to_string_lossy().parse();
                found.push((
                    handle.expect("a number"),
                    columns[8].parse().expect("a number"),
                ));
            }
        }
    }
    found
}

fn room(handle: i32, bytes: libc::c_int) {
    // SAFETY: the value outlives the call, and its size is given.
    let status = unsafe {
        libc::setsockopt(
            handle,
            libc::SOL_SOCKET,
            libc::SO_RCVBUF,
            (&raw const bytes).cast(),
            size_of::<libc::c_int>() as libc::socklen_t,
        )
    };
    assert_eq!(status, 0);
}

fn more_news_than_room() {
    let ear = Ear::listen();
    let sockets = news();
    assert_eq!(sockets.len(), 1, "one watch, whoever listens");
    let (handle, lost) = sockets[0];
    room(handle, 1);
    sh("seq 0 4999 | awk '{print \"route add 100.\" int($1/250) \".\" $1%250 \".0/24 dev cafe\"}' \
            > /run/batch-add
        sed s/add/del/ /run/batch-add > /run/batch-del");
    // Whether the last of it finds room is left to chance, so more than once.
    for (card, router) in [("cafe", "10.0.0.1"), ("home", "192.168.1.1")].repeat(5) {
        ear.silence("5000 routes of somebody else come and go", || {
            sh("ip -batch /run/batch-add; ip -batch /run/batch-del");
        });
        ear.change(&format!("to {card}"), || {
            sh(&format!(
                "ip route replace default via {router} dev {card} metric 100"
            ));
        })
        .is(&[Route])
        .is_prompt();
    }
    println!("  the kernel could not say {} things", news()[0].1 - lost);
    assert!(news()[0].1 > lost);
    room(handle, 1024 * 1024);
}

/// New ones are refused, and those that are open stay as they are.
fn handles(most: libc::rlim_t) {
    let limit = libc::rlimit {
        rlim_cur: most,
        rlim_max: 1024,
    };
    // SAFETY: the limit outlives the call.
    assert_eq!(unsafe { libc::setrlimit(libc::RLIMIT_NOFILE, &limit) }, 0);
}

fn the_watch_breaks_off() {
    let ear = Ear::listen();
    ear.change("without handles, and another way out meanwhile", || {
        let mut later = Command::new("sh")
            .args([
                "-ec",
                "sleep 0.5; ip route replace default via 10.0.0.1 dev cafe metric 100",
            ])
            .spawn()
            .expect("the tool starts");
        handles(0);
        network::set_own_tunnel(None);
        assert!(later.wait().expect("it ends").success());
        handles(1024);
        thread::sleep(Duration::from_secs(1));
    })
    .is(&[Route, WatchRestarted])
    .online(true);
    ear.change("and back", || {
        sh("ip route replace default via 192.168.1.1 dev home metric 100");
    })
    .is(&[Route])
    .is_prompt();
}

fn waking_up() {
    let ear = Ear::listen();
    let say = |connection: &zbus::Connection, is_going_to_sleep: bool| {
        block_on(connection.emit_signal(
            None::<zbus::names::BusName<'_>>,
            "/org/freedesktop/login1",
            "org.freedesktop.login1.Manager",
            "PrepareForSleep",
            &is_going_to_sleep,
        ))
        .expect("the signal");
    };
    let anybody = block_on(zbus::Connection::system()).expect("the bus");
    ear.silence("somebody makes it up", || say(&anybody, false));
    let system = block_on(zbus::Connection::system()).expect("the bus");
    block_on(system.request_name("org.freedesktop.login1")).expect("the name");
    ear.silence("going to sleep", || say(&system, true));
    ear.change("waking up", || say(&system, false))
        .is(&[Woke])
        .online(true)
        .is_prompt();
}
