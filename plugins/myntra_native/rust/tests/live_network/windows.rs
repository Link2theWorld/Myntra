use std::net::IpAddr;
use std::process::Command;
use std::ptr::null_mut;
use std::thread;
use std::time::{Duration, Instant};

use myntra_native::api::network::NetworkCause::{Address, Dns, Link, OtherVpn, Route, Woke};
use myntra_native::base::message_thread::CLASS;
use myntra_native::network;
use windows_sys::Win32::Foundation::{FILETIME, HWND};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, GetProcessTimes};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    FindWindowExW, GetWindowThreadProcessId, PBT_APMRESUMEAUTOMATIC, PBT_APMSUSPEND, SendMessageW,
    WM_POWERBROADCAST,
};

use crate::support::Check;
use crate::{Ear, NOTHING, PATIENCE, patiently, run};

pub const CHECKS: &[Check] = &[
    ("how it is comes first", || {
        Box::pin(patiently(crate::how_it_is_comes_first))
    }),
    ("another way out", || Box::pin(patiently(another_way_out))),
    ("the cable", || Box::pin(patiently(the_cable))),
    ("no network at all", || {
        Box::pin(patiently(no_network_at_all))
    }),
    ("addresses", || Box::pin(patiently(addresses))),
    ("servers for names", || {
        Box::pin(patiently(servers_for_names))
    }),
    ("what does not lead out", || {
        Box::pin(patiently(what_does_not_lead_out))
    }),
    ("our own vpn", || Box::pin(patiently(our_own_vpn))),
    ("another vpn", || Box::pin(patiently(another_vpn))),
    ("waking up", || Box::pin(patiently(waking_up))),
    NOTHING,
];

fn sh(script: &str) -> String {
    let script = format!(
        "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'\n{script}"
    );
    run(
        "pwsh",
        &["-NoProfile", "-NonInteractive", "-Command", &script],
    )
}

/// Two cards that lead nowhere, but have the same router.
pub fn prepare() {
    sh("foreach ($card in 'home', 'cafe') {
          New-VMSwitch -Name $card -SwitchType Internal | Out-Null
          Rename-NetAdapter \"vEthernet ($card)\" $card
          Set-NetIPInterface -InterfaceAlias $card -InterfaceMetric 1 -Dhcp Disabled
        }
        New-NetIPAddress -InterfaceAlias home -IPAddress 10.77.0.2 -PrefixLength 24 | Out-Null
        New-NetIPAddress -InterfaceAlias cafe -IPAddress 10.77.0.3 -PrefixLength 24 | Out-Null
        Set-DnsClientServerAddress -InterfaceAlias home, cafe -ServerAddresses 10.77.0.1
        Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, InterfaceType | Out-String");
    thread::sleep(Duration::from_secs(5));
}

/// Before every other way for as long as this is, and the lower the metric the more so.
struct Way(&'static str);

impl Way {
    fn new(card: &'static str, metric: u32) -> Self {
        sh(&format!(
            "New-NetRoute -InterfaceAlias {card} -DestinationPrefix 0.0.0.0/0 `
               -NextHop 10.77.0.1 -RouteMetric {metric} | Out-Null"
        ));
        Self(card)
    }
}

impl Drop for Way {
    fn drop(&mut self) {
        let remove = format!(
            "Remove-NetRoute -InterfaceAlias {} -DestinationPrefix 0.0.0.0/0 -Confirm:$false",
            self.0
        );
        let status = Command::new("pwsh")
            .args(["-NoProfile", "-NonInteractive", "-Command", &remove])
            .status();
        assert!(status.is_ok_and(|status| status.success()) || thread::panicking());
    }
}

fn another_way_out() {
    let ear = Ear::listen();
    let (mut home, mut cafe) = (None, None);
    ear.change("to home", || home = Some(Way::new("home", 2)))
        .has(Route)
        .online(true)
        .other_vpn(false)
        .is_prompt();
    ear.change("to cafe, where the router has the same address", || {
        cafe = Some(Way::new("cafe", 0));
    })
    .is(&[Route])
    .online(true)
    .is_prompt();
    ear.change("and back", || drop(cafe.take()))
        .is(&[Route])
        .is_prompt();
    ear.silence("a dearer way", || drop(Way::new("cafe", 900)));
    ear.change("as at first", || drop(home.take()))
        .has(Route)
        .is_prompt();
}

fn the_cable() {
    let _home = Way::new("home", 0);
    let ear = Ear::listen();
    ear.change("out", || {
        sh("Disable-NetAdapter home -Confirm:$false");
    })
    .has(Route)
    .online(true)
    .is_prompt();
    // Windows takes a second or two to find out whether the address is free, and
    // remembers the route but not how good it is.
    ear.change("in", || {
        sh("Enable-NetAdapter home -Confirm:$false
            while (!(Get-NetRoute -InterfaceAlias home -DestinationPrefix 0.0.0.0/0 -ErrorAction Ignore)) { Start-Sleep -Milliseconds 50 }
            Set-NetRoute -InterfaceAlias home -DestinationPrefix 0.0.0.0/0 -RouteMetric 0");
        let end = Instant::now() + PATIENCE;
        while crate::way_out() != Some(IpAddr::from([10, 77, 0, 2])) {
            assert!(Instant::now() < end, "the card works again");
            thread::sleep(Duration::from_millis(5));
        }
    })
    .has(Route)
    .online(true)
    .is_prompt();
    ear.silence("of a card that is not in use", || {
        sh("Restart-NetAdapter cafe; Start-Sleep 4");
    });
}

fn no_network_at_all() {
    let routes = sh(
        "Get-NetRoute -DestinationPrefix 0.0.0.0/0 -PolicyStore ActiveStore |
         ForEach-Object { \"$($_.InterfaceIndex) $($_.NextHop) $($_.RouteMetric)\" }",
    );
    let routes: Vec<Vec<&str>> = routes
        .lines()
        .map(|line| line.split_whitespace().collect())
        .collect();
    let ear = Ear::listen();
    ear.change("gone", || {
        sh("Remove-NetRoute -DestinationPrefix 0.0.0.0/0 -PolicyStore ActiveStore -Confirm:$false");
    })
    .has(Link)
    .online(false)
    .is_prompt();
    ear.change("back", || {
        for route in &routes {
            sh(&format!(
                "New-NetRoute -InterfaceIndex {} -DestinationPrefix 0.0.0.0/0 -NextHop {} -RouteMetric {} -PolicyStore ActiveStore | Out-Null",
                route[0], route[1], route[2]
            ));
        }
    })
    .has(Link)
    .online(true)
    .is_prompt();
}

fn addresses() {
    let _home = Way::new("home", 0);
    let ear = Ear::listen();
    ear.change("one more", || {
        sh("New-NetIPAddress -InterfaceAlias home -IPAddress 10.77.0.99 -PrefixLength 24 | Out-Null
            Start-Sleep 4");
    })
    .is(&[Address])
    .online(true);
    ear.silence("for longer", || {
        sh("foreach ($hours in 8, 9) {
              Set-NetIPAddress -IPAddress 10.77.0.99 -ValidLifetime (New-TimeSpan -Hours $hours) -PreferredLifetime (New-TimeSpan -Hours 7)
            }");
    });
    ear.change("one less", || {
        sh("Remove-NetIPAddress -IPAddress 10.77.0.99 -Confirm:$false");
    })
    .is(&[Address])
    .online(true)
    .is_prompt();
}

fn servers_for_names() {
    let _home = Way::new("home", 0);
    let set = |servers: &str| {
        sh(&format!(
            "Set-DnsClientServerAddress -InterfaceAlias home -ServerAddresses {servers}"
        ));
    };
    let ear = Ear::listen();
    ear.change("others", || set("9.9.9.9, 1.1.1.1"))
        .is(&[Dns])
        .online(true)
        .is_prompt();
    ear.silence("the same once more", || set("9.9.9.9, 1.1.1.1"));
    ear.silence("of a card that is not in use", || {
        sh(
            "Set-DnsClientServerAddress -InterfaceAlias cafe -ServerAddresses 9.9.9.9
            Set-DnsClientServerAddress -InterfaceAlias cafe -ServerAddresses 10.77.0.1",
        );
    });
    ear.change("as before", || set("10.77.0.1")).is(&[Dns]);
}

fn what_does_not_lead_out() {
    let ear = Ear::listen();
    ear.silence("50 containers come and go", || {
        sh("foreach ($number in 1..50) {
              New-NetIPAddress -InterfaceAlias cafe -IPAddress 172.30.0.$number -PrefixLength 24 | Out-Null
              New-NetRoute -InterfaceAlias cafe -DestinationPrefix 172.31.$number.0/24 -NextHop 172.30.0.$number -PolicyStore ActiveStore | Out-Null
            }
            Remove-NetIPAddress -IPAddress 172.30.0.* -Confirm:$false
            foreach ($number in 1..3) { New-VMSwitch -Name many$number -SwitchType Internal | Out-Null }
            foreach ($number in 1..3) { Remove-VMSwitch many$number -Force }");
    });
}

const WIREGUARD: &str = r"C:\Program Files\WireGuard\wireguard.exe";

/// A real one that reaches nobody.
fn connect(name: &str, routes: &str) {
    let folder = std::env::temp_dir();
    let file = folder.join(format!("{name}.conf"));
    let key = run(r"C:\Program Files\WireGuard\wg.exe", &["genkey"]);
    let text = format!(
        "[Interface]\nPrivateKey = {key}\nAddress = 10.117.0.1/30\nDNS = 10.117.0.2\n\
         [Peer]\nPublicKey = {key}\nEndpoint = 192.0.2.1:9\nAllowedIPs = {routes}\n"
    );
    std::fs::write(&file, text).expect("the settings of the tunnel");
    run(
        WIREGUARD,
        &["/installtunnelservice", &file.to_string_lossy()],
    );
    sh(&format!(
        "while (!(Get-NetRoute -InterfaceAlias {name} -DestinationPrefix 10.117.0.0/30 -ErrorAction Ignore)) {{ Start-Sleep -Milliseconds 50 }}
         Get-NetAdapter {name} | Out-Null"
    ));
}

fn disconnect(name: &str) {
    run(WIREGUARD, &["/uninstalltunnelservice", name]);
    sh(&format!(
        "while (Get-NetAdapter {name} -ErrorAction Ignore) {{ Start-Sleep -Milliseconds 50 }}"
    ));
}

const HALVES: &str = "0.0.0.0/1, 128.0.0.0/1";

fn our_own_vpn() {
    const NAME: &str = "MyntraConcordHelper";
    network::set_own_tunnel(Some(NAME.to_owned()));
    let ear = Ear::listen();
    ear.silence("connected", || connect(NAME, HALVES));
    let mut home = None;
    ear.change("another way out below it", || {
        home = Some(Way::new("home", 0));
    })
    .has(Route)
    .online(true)
    .other_vpn(false);
    ear.change("and back", || drop(home.take()))
        .has(Route)
        .online(true)
        .other_vpn(false);
    ear.silence("its name is gone before it is", || {
        network::set_own_tunnel(None);
    });
    ear.silence("disconnected", || disconnect(NAME));
}

fn another_vpn() {
    let ear = Ear::listen();
    ear.change("connected", || connect("office", HALVES))
        .has(OtherVpn)
        .online(true)
        .other_vpn(true);
    ear.change("gone", || disconnect("office"))
        .has(OtherVpn)
        .online(true)
        .other_vpn(false);
    ear.silence("one for a company only", || {
        connect("office", "10.20.0.0/16");
        disconnect("office");
    });
}

fn waking_up() {
    let ear = Ear::listen();
    let class: Vec<u16> = CLASS.encode_utf16().chain([0]).collect();
    let mut window: HWND = null_mut();
    loop {
        // SAFETY: the class is nul-terminated, and the window comes from the same call.
        window = unsafe { FindWindowExW(null_mut(), window, class.as_ptr(), std::ptr::null()) };
        assert!(!window.is_null(), "the window for messages");
        let mut process = 0;
        // SAFETY: the number outlives the call.
        unsafe { GetWindowThreadProcessId(window, &mut process) };
        if process == std::process::id() {
            break;
        }
    }
    let window = window as usize;
    let say = |what: u32| {
        // SAFETY: a message without any pointers.
        unsafe { SendMessageW(window as HWND, WM_POWERBROADCAST, what as usize, 0) };
    };
    ear.silence("going to sleep", || say(PBT_APMSUSPEND));
    ear.change("waking up", || say(PBT_APMRESUMEAUTOMATIC))
        .is(&[Woke])
        .online(true)
        .is_prompt();
}

/// All of the time that this process has had a processor.
pub fn busy() -> Duration {
    let mut times = [FILETIME::default(); 4];
    let [made, ended, kernel, user] = &mut times;
    // SAFETY: the four outlive the call.
    unsafe { GetProcessTimes(GetCurrentProcess(), made, ended, kernel, user) };
    let of = |time: FILETIME| u64::from(time.dwHighDateTime) << 32 | u64::from(time.dwLowDateTime);
    Duration::from_nanos((of(*kernel) + of(*user)) * 100)
}
