//! Changes the real proxy settings. What is there is read with the tools of the system,
//! and not with what is being tested.

mod support;

use std::net::{Ipv4Addr, TcpListener};
use std::process::Command;
use std::sync::OnceLock;
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

use myntra_native::api::proxy::{ProxyHold, ProxyNotice, ProxyOutcome, ProxyReport, ProxyWish};
use myntra_native::base::background::block_on;
use myntra_native::base::{FailureKind, edition};
use myntra_native::proxy;
use myntra_native::wiring::Farewell;

/// This program once more, in another part.
const LEAVES: &str = "--leaves-for-an-update";
const OPENED_AGAIN: &str = "--after-crash";

fn main() {
    let arguments: Vec<_> = std::env::args().collect();
    let has = |flag: &str| arguments.iter().any(|argument| argument == flag);
    edition::choose("stage").expect("the stage edition");
    if has("--watch-system-proxy") {
        std::process::exit(proxy::watch());
    } else if has(LEAVES) {
        leave_for_an_update(&arguments);
    } else if has(OPENED_AGAIN) {
        std::fs::write(opened_again(), "").expect("a trace");
        return;
    } else if has("--ignored") {
        #[cfg(target_os = "linux")]
        linux::pretend_a_system_bus();
        let at_first = AT_FIRST.get_or_init(system::look);
        println!("  at first {at_first:?}");
    }
    support::live(&[
        ("four originals come back", || Box::pin(four_originals())),
        ("what the user changed stays", || {
            Box::pin(a_change_of_the_user())
        }),
        (
            "a closed port changes nothing",
            || Box::pin(a_closed_port()),
        ),
        ("it is quick, and idle when all is right", || {
            Box::pin(it_is_quick())
        }),
        ("what an older version left goes", || {
            Box::pin(left_by_an_older_version())
        }),
        ("a list with mistakes in it is still set", || {
            Box::pin(a_list_with_mistakes())
        }),
        ("others are noticed", || Box::pin(others_are_noticed())),
        ("an update opens nothing", || Box::pin(an_update())),
        #[cfg(target_os = "macos")]
        ("five services, and one that refuses", || {
            Box::pin(mac::five_services())
        }),
        #[cfg(target_os = "macos")]
        (
            "a new service is covered",
            || Box::pin(mac::a_new_service()),
        ),
        #[cfg(windows)]
        ("a vpn has settings of its own", || {
            Box::pin(windows::a_vpn())
        }),
        #[cfg(windows)]
        ("the end of the session puts it back", || {
            Box::pin(windows::the_end_of_the_session())
        }),
        #[cfg(windows)]
        ("locked by an administrator", || Box::pin(windows::locked())),
        #[cfg(windows)]
        ("something is run as whoever has the desktop", || {
            Box::pin(windows::as_the_desktop_user())
        }),
        #[cfg(windows)]
        ("an installer leaves it alone", || {
            Box::pin(windows::an_installer())
        }),
        #[cfg(target_os = "linux")]
        ("locked by an administrator", || Box::pin(linux::locked())),
        #[cfg(target_os = "linux")]
        ("gnome gets one change", || Box::pin(linux::one_change())),
        #[cfg(target_os = "linux")]
        ("a shutdown waits until it is put back", || {
            Box::pin(linux::a_shutdown())
        }),
        ("nothing is left of all this", || {
            Box::pin(a_fresh_computer())
        }),
    ]);
}

static AT_FIRST: OnceLock<Vec<String>> = OnceLock::new();

async fn a_fresh_computer() {
    system::fresh();
    assert_eq!(Some(&system::look()), AT_FIRST.get());
}

/// The usual list of Myntra.
fn usual_list() -> Vec<String> {
    let mut list = vec!["localhost".to_owned(), "*.local".to_owned()];
    list.extend(["127.*", "10.*", "192.168.*"].map(str::to_owned));
    list.extend((16..32).map(|part| format!("172.{part}.*")));
    if cfg!(windows) {
        list.push("<local>".to_owned());
    }
    list
}

/// Stands for the port of the Core.
struct Core(TcpListener);

impl Core {
    fn open() -> Self {
        Self(TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("a port"))
    }

    fn port(&self) -> u16 {
        self.0.local_addr().expect("its address").port()
    }

    async fn take_over(&self) -> ProxyReport {
        take_over(self.port(), usual_list()).await
    }
}

async fn take_over(port: u16, bypass: Vec<String>) -> ProxyReport {
    proxy::take_over(ProxyWish { port, bypass })
        .await
        .expect("it is taken over")
}

async fn restore() -> ProxyReport {
    proxy::restore().await.expect("it is put back")
}

fn run(program: &str, arguments: &[&str]) -> String {
    let output = Command::new(program)
        .args(arguments)
        .output()
        .unwrap_or_else(|error| panic!("{program}: {error}"));
    assert!(
        output.status.success(),
        "{program} {arguments:?}: {}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr),
    );
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn is_ours(port: u16) -> bool {
    system::is_set_to(port)
}

async fn four_originals() {
    for (name, set) in system::ORIGINALS {
        if *name != "a proxy and a list" && !support::is_full() {
            continue;
        }
        set();
        let before = system::look();
        let core = Core::open();
        assert_eq!(core.take_over().await.outcome, ProxyOutcome::Done, "{name}");
        assert!(is_ours(core.port()), "{name}: {:#?}", system::look());
        assert_eq!(proxy::inspect().await, Ok(ProxyHold::Held));
        assert_eq!(restore().await.outcome, ProxyOutcome::Done, "{name}");
        assert_eq!(system::look(), before, "{name}");
        assert_eq!(proxy::inspect().await, Ok(ProxyHold::NotHeld));
        println!("  {name}: as before");
    }
    system::nothing();
}

async fn a_change_of_the_user() {
    system::nothing();
    let core = Core::open();
    core.take_over().await;
    system::a_proxy();
    let theirs = system::look();
    assert_eq!(proxy::inspect().await, Ok(ProxyHold::ChangedByOthers));
    let report = restore().await;
    let reasons: Vec<_> = report.skipped.iter().map(|skip| skip.reason).collect();
    assert!(reasons.contains(&FailureKind::Busy), "{report:?}");
    assert!(
        system::has_their_proxy(),
        "{theirs:#?} {:#?}",
        system::look()
    );
    system::nothing();
}

async fn a_closed_port() {
    system::nothing();
    let before = system::look();
    let port = Core::open().port();
    let wish = ProxyWish {
        port,
        bypass: usual_list(),
    };
    let begun = Instant::now();
    let failure = proxy::take_over(wish).await.expect_err("nobody listens");
    assert_eq!(failure.kind, FailureKind::NotReady);
    assert!(begun.elapsed() < Duration::from_secs(4));
    assert_eq!(system::look(), before);
    assert_eq!(restore().await.outcome, ProxyOutcome::NothingToDo);
}

async fn it_is_quick() {
    system::nothing();
    let core = Core::open();
    let mut times: [Vec<Duration>; 3] = Default::default();
    for _ in 0..9 {
        let mut begun = Instant::now();
        let mut lap = |at: usize| {
            times[at].push(begun.elapsed());
            begun = Instant::now();
        };
        core.take_over().await;
        lap(0);
        core.take_over().await;
        lap(1);
        restore().await;
        lap(2);
    }
    times.iter_mut().for_each(|times| times.sort());
    let [on, again, off] = times.each_ref().map(|times| times[times.len() / 2]);
    println!("  on {on:.1?}, when it is right already {again:.1?}, off {off:.1?}");
    println!("  all of them {times:.1?}");
    assert!(on < system::QUICK && off < system::QUICK);
    assert!(again < system::QUICK / 4);

    core.take_over().await;
    let traces = system::traces();
    core.take_over().await;
    assert_eq!(system::traces(), traces, "something was written again");
    restore().await;
}

async fn left_by_an_older_version() {
    for (name, leave) in system::OLDER {
        system::nothing();
        let core = Core::open();
        let port = core.port();
        leave(port);
        let before = system::look();
        let cleared = proxy::clear_leftovers(port).await.expect("it looks");
        assert_eq!(cleared.outcome, ProxyOutcome::NothingToDo, "{name}");
        assert_eq!(system::look(), before, "{name}: somebody listens there");
        drop(core);
        let begun = Instant::now();
        let cleared = proxy::clear_leftovers(port).await.expect("it clears");
        assert_eq!(cleared.outcome, ProxyOutcome::Done, "{name}");
        assert!(begun.elapsed() < Duration::from_secs(1), "{name}");
        assert!(system::is_off(), "{name}: {:#?}", system::look());
        println!("  {name}: gone in {:.1?}", begun.elapsed());
    }
    system::nothing();
}

async fn a_list_with_mistakes() {
    system::nothing();
    let core = Core::open();
    let list = ["fd00::1", "intra.example/", "", "10.0.0.0/9", " *.local "];
    let report = take_over(core.port(), list.map(str::to_owned).to_vec()).await;
    assert_eq!(report.outcome, ProxyOutcome::Done);
    assert!(is_ours(core.port()));
    println!("  left out: {:?}", report.dropped_bypass);
    restore().await;
}

/// Somebody else changes the settings, and is told of once.
async fn others_are_noticed() {
    system::nothing();
    let notices = listen();
    let core = Core::open();
    core.take_over().await;
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(notices.try_iter().collect::<Vec<_>>(), [], "that was us");
    system::a_proxy();
    let begun = Instant::now();
    assert_eq!(next(&notices), Some(ProxyNotice::ChangedByOthers));
    println!("  noticed after {:.1?}", begun.elapsed());
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(notices.try_iter().collect::<Vec<_>>(), []);
    restore().await;
    system::nothing();
}

fn opened_again() -> std::path::PathBuf {
    std::env::temp_dir().join("myntra-opened-again")
}

/// A Myntra that goes with the proxy on, as the next version goes on with it.
fn leave_for_an_update(arguments: &[String]) -> ! {
    let port = arguments.last().and_then(|port| port.parse().ok());
    block_on(async {
        take_over(port.expect("a port"), usual_list()).await;
        proxy::set_leaving(Some(Farewell::Update));
        assert_eq!(proxy::inspect().await, Ok(ProxyHold::Held));
    });
    std::process::exit(0)
}

async fn an_update() {
    system::nothing();
    let before = system::look();
    let _ = std::fs::remove_file(opened_again());
    let core = Core::open();
    let port = core.port().to_string();
    let program = std::env::current_exe().expect("this program");
    run(&program.display().to_string(), &[LEAVES, &port]);
    assert!(is_ours(core.port()));
    tokio::time::sleep(Duration::from_secs(2)).await;
    assert!(!opened_again().exists(), "the watcher has opened it");
    assert!(is_ours(core.port()));

    let cleared = proxy::clear_leftovers(core.port()).await.expect("it looks");
    assert_eq!(cleared.outcome, ProxyOutcome::NothingToDo);
    assert_eq!(proxy::inspect().await, Ok(ProxyHold::Held));
    restore().await;
    assert_eq!(system::look(), before);
}

fn listen() -> Receiver<ProxyNotice> {
    let (sender, notices) = channel();
    proxy::listen(move |notice| sender.send(notice).is_ok());
    notices
}

fn next(notices: &Receiver<ProxyNotice>) -> Option<ProxyNotice> {
    tokio::task::block_in_place(|| notices.recv_timeout(Duration::from_secs(5)).ok())
}

type Set = (&'static str, fn());
type Leave = (&'static str, fn(u16));

#[cfg(target_os = "linux")]
use linux as system;
#[cfg(target_os = "macos")]
use mac as system;
#[cfg(windows)]
use windows as system;

#[cfg(target_os = "macos")]
mod mac {
    use super::*;

    pub const QUICK: Duration = Duration::from_secs(1);
    const PROXIES: [&str; 3] = ["webproxy", "securewebproxy", "socksfirewallproxy"];

    pub const ORIGINALS: &[Set] = &[
        ("nothing", nothing),
        ("a proxy and a list", a_proxy),
        ("a script", a_script),
        ("discovery", discovery),
    ];

    pub const OLDER: &[Leave] = &[
        ("its proxy", |port| {
            for proxy in PROXIES {
                set(&format!("-set{proxy}"), &["127.0.0.1", &port.to_string()]);
            }
        }),
        ("its script", |port| {
            let url = format!("http://127.0.0.1:{port}/flclash.pac?v=3");
            set("-setautoproxyurl", &[&url]);
        }),
    ];

    fn services() -> Vec<String> {
        let list = run("networksetup", &["-listallnetworkservices"]);
        let names = list.lines().skip(1).filter(|name| !name.starts_with('*'));
        names.map(str::to_owned).collect()
    }

    fn set(what: &str, to: &[&str]) {
        for service in services() {
            run("networksetup", &[&[what, &service], to].concat());
        }
    }

    pub fn nothing() {
        for proxy in PROXIES {
            set(&format!("-set{proxy}"), &["", "0"]);
            set(&format!("-set{proxy}state"), &["off"]);
        }
        set("-setautoproxyurl", &[" "]);
        set("-setautoproxystate", &["off"]);
        set("-setproxyautodiscovery", &["off"]);
        set("-setproxybypassdomains", &["*.local", "169.254/16"]);
    }

    pub use nothing as fresh;

    pub fn a_proxy() {
        nothing();
        set("-setwebproxy", &["proxy.example", "8080"]);
        set("-setsecurewebproxy", &["proxy.example", "8443"]);
        set("-setproxybypassdomains", &["intra.example", "10.0.0.0/8"]);
    }

    fn a_script() {
        nothing();
        set("-setautoproxyurl", &["http://wpad.example/proxy.pac"]);
    }

    fn discovery() {
        nothing();
        set("-setproxyautodiscovery", &["on"]);
    }

    /// What is off is sometimes left out and sometimes written down.
    pub fn look() -> Vec<String> {
        let in_use = run("scutil", &["--proxy"]);
        let in_use = in_use.lines().filter(|line| !line.ends_with("Enable : 0"));
        let mut all: Vec<_> = in_use.map(str::to_owned).collect();
        for service in services() {
            let about = PROXIES.iter().copied();
            for what in about.chain(["autoproxyurl", "proxyautodiscovery", "proxybypassdomains"]) {
                let now = run("networksetup", &[&format!("-get{what}"), &service]);
                let now = now.replace("(null)", "");
                let now: Vec<_> = now.split_whitespace().collect();
                all.push(format!("{service} {what} {}", now.join(" ")));
            }
        }
        all
    }

    fn proxy(service: &str, proxy: &str) -> String {
        run("networksetup", &[&format!("-get{proxy}"), service])
    }

    pub fn is_set_to(port: u16) -> bool {
        services()
            .iter()
            .all(|service| is_service_set_to(service, port))
    }

    fn is_service_set_to(service: &str, port: u16) -> bool {
        PROXIES.iter().all(|what| {
            let now = proxy(service, what);
            now.contains("Enabled: Yes\nServer: 127.0.0.1\n")
                && now.contains(&format!("Port: {port}"))
        })
    }

    pub fn is_off() -> bool {
        let off = |what: &str| {
            services()
                .iter()
                .all(|s| proxy(s, what).contains("Enabled: No"))
        };
        PROXIES.iter().all(|what| off(what)) && off("autoproxyurl")
    }

    pub fn has_their_proxy() -> bool {
        services().iter().all(|service| {
            proxy(service, "webproxy").starts_with("Enabled: Yes\nServer: proxy.example")
                && run("networksetup", &["-getproxybypassdomains", service])
                    .contains("intra.example")
        })
    }

    /// The file changes with everything that is written, even when it is the same.
    pub fn traces() -> String {
        run(
            "stat",
            &[
                "-f",
                "%i %Fm",
                "/Library/Preferences/SystemConfiguration/preferences.plist",
            ],
        )
    }

    struct Services(Vec<String>);

    impl Services {
        fn add(names: &[&str]) -> Self {
            for name in names {
                run(
                    "sudo",
                    &["networksetup", "-createnetworkservice", name, "Ethernet"],
                );
            }
            Self(names.iter().map(|&name| name.to_owned()).collect())
        }
    }

    impl Drop for Services {
        fn drop(&mut self) {
            for name in &self.0 {
                let _ = Command::new("sudo")
                    .args(["networksetup", "-removenetworkservice", name])
                    .status();
            }
        }
    }

    /// Two services of the same name cannot be told apart by the tool, which then only
    /// ever finds the first.
    fn give_it_the_name_of_another(name: &str, other: &str) {
        let file = "/Library/Preferences/SystemConfiguration/preferences.plist";
        let list = run("plutil", &["-convert", "json", "-o", "-", file]);
        let list: serde_json::Value = serde_json::from_str(&list).expect("the preferences");
        let services = list["NetworkServices"].as_object().expect("its services");
        let (id, _) = services
            .iter()
            .find(|(_, service)| service["UserDefinedName"] == name)
            .expect("the service");
        let entry = format!("Set :NetworkServices:{id}:UserDefinedName {other}");
        run("sudo", &["/usr/libexec/PlistBuddy", "-c", &entry, file]);
    }

    pub async fn five_services() {
        nothing();
        let wanted = 5_usize.saturating_sub(services().len());
        let names = ["Second / 网", "Third one", "-Fourth", "Fifth", "Sixth"];
        let added = Services::add(&names[..wanted.max(3)]);
        println!("  {:?}", services());
        nothing();
        let before = look();
        let core = Core::open();
        // A Mac on a desk takes 0.4 seconds for this, and a borrowed one up to four times
        // as long. What is allowed goes by that.
        let begun = Instant::now();
        (0..40).for_each(|_| drop(proxy("Ethernet", "webproxy")));
        let pace = begun.elapsed().as_secs_f64() / 0.4;
        let allowed = QUICK.mul_f64(pace.clamp(1.0, 2.0));
        println!("  the tool takes {pace:.1} times as long here as on a desk");
        let begun = Instant::now();
        assert_eq!(core.take_over().await.outcome, ProxyOutcome::Done);
        let on = begun.elapsed();
        assert!(is_ours(core.port()));
        let begun = Instant::now();
        assert_eq!(restore().await.outcome, ProxyOutcome::Done);
        let off = begun.elapsed();
        println!(
            "  {} services: on {on:.1?}, off {off:.1?}",
            services().len()
        );
        assert!(on < allowed && off < allowed);
        assert_eq!(look(), before);

        give_it_the_name_of_another("Third one", "Second / 网");
        let report = core.take_over().await;
        assert_eq!(report.outcome, ProxyOutcome::Partly, "{report:?}");
        let missed: Vec<_> = report.skipped.iter().map(|skip| &*skip.place).collect();
        assert_eq!(missed, ["Second / 网"]);
        let others = services();
        let others = others.iter().filter(|name| *name != "Second / 网");
        for service in others {
            assert!(is_service_set_to(service, core.port()), "{service}");
        }
        assert_eq!(restore().await.outcome, ProxyOutcome::Done);
        assert!(is_off());
        // The name is there twice, and each of these takes one away.
        drop(added);
        let _ = Command::new("sudo")
            .args(["networksetup", "-removenetworkservice", "Second / 网"])
            .status();
        nothing();
    }

    pub async fn a_new_service() {
        nothing();
        let notices = listen();
        let core = Core::open();
        core.take_over().await;
        let added = Services::add(&["Plugged in later"]);
        let begun = Instant::now();
        while !is_service_set_to("Plugged in later", core.port()) {
            assert!(begun.elapsed() < Duration::from_secs(2));
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        println!("  covered after {:.1?}", begun.elapsed());
        assert_eq!(next(&notices), Some(ProxyNotice::NewPlaceCovered));
        restore().await;
        assert!(is_off());
        drop(added);
    }
}

#[cfg(windows)]
mod windows {
    use super::*;
    use std::ptr::null_mut;

    use myntra_native::base::message_thread;
    use myntra_native::base::win::wide;
    use windows_sys::Win32::Networking::WinInet::*;
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        ENDSESSION_CLOSEAPP, SendMessageW, WM_ENDSESSION,
    };

    pub const QUICK: Duration = Duration::from_millis(200);
    const KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings";

    pub const ORIGINALS: &[Set] = &[
        ("nothing", nothing),
        ("a proxy and a list", a_proxy),
        ("a script", || {
            set(5, "", "", "http://wpad.example/proxy.pac");
        }),
        ("discovery", || set(9, "", "", "")),
    ];

    pub const OLDER: &[Leave] = &[
        ("its proxy", |port| {
            set(3, &format!("127.0.0.1:{port}"), "<local>", "");
        }),
        ("its script", |port| {
            set(5, "", "", &format!("http://127.0.0.1:{port}/flclash.pac"));
        }),
    ];

    /// As the settings of Windows do it, for the local network.
    fn set(flags: u32, server: &str, bypass: &str, script: &str) {
        let mut texts = [wide(server), wide(bypass), wide(script)];
        let mut options = [INTERNET_PER_CONN_OPTIONW::default(); 4];
        options[0].dwOption = INTERNET_PER_CONN_FLAGS;
        options[0].Value.dwValue = flags;
        let names = [
            INTERNET_PER_CONN_PROXY_SERVER,
            INTERNET_PER_CONN_PROXY_BYPASS,
            INTERNET_PER_CONN_AUTOCONFIG_URL,
        ];
        for ((option, name), text) in options[1..].iter_mut().zip(names).zip(&mut texts) {
            option.dwOption = name;
            option.Value.pszValue = text.as_mut_ptr();
        }
        let list = INTERNET_PER_CONN_OPTION_LISTW {
            dwSize: size_of::<INTERNET_PER_CONN_OPTION_LISTW>() as u32,
            dwOptionCount: 4,
            pOptions: options.as_mut_ptr(),
            ..Default::default()
        };
        // SAFETY: the list and what it points to outlive the call.
        let is_set = unsafe {
            InternetSetOptionW(
                null_mut(),
                INTERNET_OPTION_PER_CONNECTION_OPTION,
                (&raw const list).cast(),
                list.dwSize,
            )
        };
        assert_ne!(is_set, 0);
    }

    pub fn nothing() {
        set(1, "", "", "");
    }

    /// Out of the box it looks for a proxy in the network.
    pub fn fresh() {
        set(9, "", "", "");
    }

    pub fn a_proxy() {
        set(3, "proxy.example:8080", "*.intra.example;<local>", "");
    }

    fn values() -> String {
        run("reg", &["query", KEY])
    }

    fn value(name: &str) -> String {
        let all = values();
        let line = all.lines().find(|line| line.trim().starts_with(name));
        let words = line.map(|line| line.split_whitespace().skip(2).collect::<Vec<_>>());
        words.unwrap_or_default().join(" ")
    }

    /// The values, and what each connection has in full. The second number of those
    /// counts how often they were written.
    pub fn look() -> Vec<String> {
        let names = [
            "ProxyEnable",
            "ProxyServer",
            "ProxyOverride",
            "AutoConfigURL",
        ];
        let plain = names.map(|name| format!("{name} {}", value(name)));
        let connections = run("reg", &["query", &format!(r"{KEY}\Connections")]);
        let connections = connections
            .lines()
            .filter(|line| line.contains("REG_BINARY"))
            .map(|line| {
                let (name, content) = line.split_once("REG_BINARY").expect("a value");
                let content = content.trim();
                let rest = content.get(16..).unwrap_or_default();
                format!("{} {} {rest}", name.trim(), &content[..8])
            });
        plain.into_iter().chain(connections).collect()
    }

    pub fn is_set_to(port: u16) -> bool {
        value("ProxyEnable") == "0x1" && value("ProxyServer") == format!("127.0.0.1:{port}")
    }

    pub fn is_off() -> bool {
        value("ProxyEnable") == "0x0" && value("AutoConfigURL").is_empty()
    }

    pub fn has_their_proxy() -> bool {
        value("ProxyEnable") == "0x1"
            && value("ProxyServer") == "proxy.example:8080"
            && value("ProxyOverride") == "*.intra.example;<local>"
    }

    pub fn traces() -> String {
        run("reg", &["query", &format!(r"{KEY}\Connections")])
    }

    fn powershell(script: &str) -> String {
        run("powershell", &["-NoProfile", "-Command", script])
    }

    struct Vpn;

    impl Drop for Vpn {
        fn drop(&mut self) {
            powershell("Remove-VpnConnection -Name 'Office 网' -Force");
            // Windows keeps what belonged to it, under a name that its older half can spell.
            powershell(
                "$key = 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings';\
                 Remove-ItemProperty \"$key\\Connections\" -Name 'Office ?'",
            );
        }
    }

    pub async fn a_vpn() {
        nothing();
        powershell("Add-VpnConnection -Name 'Office 网' -ServerAddress vpn.example");
        let _vpn = Vpn;
        let count = || traces().matches("REG_BINARY").count();
        let (before, entries) = (look(), count());
        let core = Core::open();
        assert_eq!(core.take_over().await.outcome, ProxyOutcome::Done);
        let port: String = format!("127.0.0.1:{}", core.port())
            .bytes()
            .map(|byte| format!("{byte:02X}"))
            .collect();
        let all = traces();
        let ours: Vec<_> = all.lines().filter(|line| line.contains(&port)).collect();
        assert!(
            ours.iter().any(|line| line.contains("Office")) && ours.len() >= 2,
            "{all}"
        );
        assert_eq!(restore().await.outcome, ProxyOutcome::Done);
        let after: Vec<_> = look();
        println!("  {entries} entries before, {} after", count());
        for line in &after {
            assert!(
                before.contains(line) || line.contains("Office"),
                "{line} is new"
            );
        }
        assert!(!traces().contains(&port));
    }

    pub async fn locked() {
        const POLICY: &str =
            r"HKLM\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings";
        let name = ["/v", "ProxySettingsPerUser"];
        nothing();
        let before = look();
        let value = ["/t", "REG_DWORD", "/d", "0", "/f"];
        run("reg", &[&["add", POLICY], &name[..], &value].concat());
        let core = Core::open();
        let wish = ProxyWish {
            port: core.port(),
            bypass: usual_list(),
        };
        let told = proxy::take_over(wish).await;
        run("reg", &[&["delete", POLICY], &name[..], &["/f"]].concat());
        let failure = told.expect_err("it has no effect");
        assert_eq!(failure.kind, FailureKind::ManagedByAdmin);
        assert_eq!(look(), before);
    }

    fn end_session(flags: isize) -> Duration {
        let window = message_thread::window().expect("the window");
        let begun = Instant::now();
        tokio::task::block_in_place(|| {
            // SAFETY: a message of plain numbers to a window of this process.
            unsafe { SendMessageW(window as _, WM_ENDSESSION, 1, flags) }
        });
        begun.elapsed()
    }

    pub async fn the_end_of_the_session() {
        a_proxy();
        let before = look();
        let core = Core::open();
        core.take_over().await;
        let took = end_session(0);
        assert_eq!(look(), before);
        println!("  put back in {took:.1?}");
        assert!(took < Duration::from_secs(1));
        stay_after_all().await;
        nothing();
    }

    pub async fn an_installer() {
        nothing();
        let core = Core::open();
        core.take_over().await;
        end_session(ENDSESSION_CLOSEAPP as isize);
        assert!(is_set_to(core.port()), "the next version goes on with it");
        let watchers = powershell(
            "@(Get-CimInstance Win32_Process -Filter \"Name LIKE 'live_proxy%'\" | \
             Where-Object CommandLine -Match '--watch-system-proxy').Count",
        );
        assert_eq!(watchers.trim(), "0");
        stay_after_all().await;
        restore().await;
        assert!(is_off());
    }

    /// Here that is who runs this as well, and all the steps are the same.
    pub async fn as_the_desktop_user() {
        let _ = std::fs::remove_file(opened_again());
        let user = proxy::windows::desktop_user().expect("a desktop");
        let code = user.expect("somebody has it").run(&[OPENED_AGAIN]);
        assert_eq!(code, Ok(0));
        assert!(opened_again().exists(), "it has not run");
        assert!(matches!(proxy::windows::whose_desktop_is_it(), Ok(None)));
    }

    /// Nobody does in real life.
    async fn stay_after_all() {
        proxy::set_leaving(None);
        let _ = proxy::inspect().await;
    }
}

#[cfg(target_os = "linux")]
mod linux {
    use super::*;
    use std::path::PathBuf;

    use futures_util::StreamExt;
    use myntra_native::base::bus;

    pub const QUICK: Duration = Duration::from_millis(500);

    pub const ORIGINALS: &[Set] = &[
        ("nothing", nothing),
        ("no file either", || {
            nothing();
            std::fs::remove_file(file()).expect("the file of KDE");
        }),
        ("a proxy and a list", a_proxy),
        ("a script", || {
            nothing();
            gnome("", "autoconfig-url", "'http://wpad.example/proxy.pac'");
            gnome("", "mode", "'auto'");
            kde("Proxy Config Script", "http://wpad.example/proxy.pac");
            kde("ProxyType", "2");
        }),
        ("discovery", || {
            nothing();
            gnome("", "mode", "'auto'");
            kde("ProxyType", "3");
        }),
    ];

    pub const OLDER: &[Leave] = &[
        ("its proxy", |port| {
            for part in [".http", ".https", ".socks"] {
                gnome(part, "host", "'127.0.0.1'");
                gnome(part, "port", &port.to_string());
            }
            gnome("", "mode", "'manual'");
            for (key, scheme) in [
                ("httpProxy", "http"),
                ("httpsProxy", "http"),
                ("socksProxy", "socks"),
            ] {
                kde(key, &format!("{scheme}://127.0.0.1:{port}"));
            }
            kde("ProxyType", "1");
        }),
        ("its script", |port| {
            let url = format!("http://127.0.0.1:{port}/flclash.pac");
            gnome("", "autoconfig-url", &format!("'{url}'"));
            gnome("", "mode", "'auto'");
            kde("Proxy Config Script", &url);
            kde("ProxyType", "2");
        }),
    ];

    fn is_kde() -> bool {
        std::env::var("XDG_CURRENT_DESKTOP").is_ok_and(|name| name == "KDE")
    }

    fn gnome(part: &str, key: &str, value: &str) {
        let schema = format!("org.gnome.system.proxy{part}");
        run("gsettings", &["set", &schema, key, value]);
    }

    fn kde(key: &str, value: &str) {
        if is_kde() {
            let place = ["--file", "kioslaverc", "--group", "Proxy Settings", "--key"];
            run("kwriteconfig6", &[&place[..], &[key, "--", value]].concat());
        }
    }

    fn file() -> PathBuf {
        let folder = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from);
        let home = || PathBuf::from(std::env::var_os("HOME").expect("a home")).join(".config");
        folder.unwrap_or_else(home).join("kioslaverc")
    }

    pub fn nothing() {
        run("dconf", &["reset", "-f", "/system/proxy/"]);
        std::fs::write(file(), "").expect("the file of KDE");
    }

    pub use nothing as fresh;

    pub fn a_proxy() {
        nothing();
        gnome(".http", "host", "'proxy.example'");
        gnome(".http", "port", "8080");
        gnome("", "ignore-hosts", "['intra.example', '10.0.0.0/8']");
        gnome("", "mode", "'manual'");
        kde("httpProxy", "http://proxy.example 8080");
        kde("NoProxyFor", " intra.example,a\\b");
        kde("ReversedException", "true");
        kde("ProxyType", "1");
    }

    /// The order of the lines in the file of KDE means nothing, and an empty one is as
    /// good as none.
    pub fn look() -> Vec<String> {
        let file = std::fs::read_to_string(file()).unwrap_or_default();
        let mut lines: Vec<_> = file.lines().map(str::to_owned).collect();
        lines.sort();
        lines.push(run("dconf", &["dump", "/system/proxy/"]));
        lines
    }

    pub fn is_set_to(port: u16) -> bool {
        let all = run("gsettings", &["list-recursively", "org.gnome.system.proxy"]);
        let has = |line: String| all.lines().any(|known| known == line);
        let is_gnome_set = has("org.gnome.system.proxy mode 'manual'".to_owned())
            && ["http", "https", "socks"].iter().all(|part| {
                has(format!("org.gnome.system.proxy.{part} host '127.0.0.1'"))
                    && has(format!("org.gnome.system.proxy.{part} port {port}"))
            });
        let file = std::fs::read_to_string(file()).unwrap_or_default();
        let is_kde_set = file.lines().any(|line| line == "ProxyType=1")
            && file
                .lines()
                .any(|line| line == format!("socksProxy=socks://127.0.0.1:{port}"))
            && !file.lines().any(|line| line == "ReversedException=true");
        is_gnome_set && (is_kde_set || !is_kde())
    }

    pub fn is_off() -> bool {
        let mode = run("gsettings", &["get", "org.gnome.system.proxy", "mode"]);
        let file = std::fs::read_to_string(file()).unwrap_or_default();
        mode.trim() == "'none'" && !file.contains("ProxyType")
    }

    pub fn has_their_proxy() -> bool {
        let host = run("gsettings", &["get", "org.gnome.system.proxy.http", "host"]);
        let file = std::fs::read_to_string(file()).unwrap_or_default();
        host.trim() == "'proxy.example'"
            && (!is_kde() || file.contains("httpProxy=http://proxy.example 8080"))
    }

    pub fn traces() -> String {
        let home = PathBuf::from(std::env::var_os("HOME").expect("a home"));
        let folder = file().parent().map(|folder| folder.join("dconf/user"));
        let paths = [Some(file()), folder, Some(home.join(".config/dconf/user"))];
        let times = paths.into_iter().flatten().map(|path| {
            let about = std::fs::metadata(path).and_then(|about| about.modified());
            format!("{about:?}")
        });
        times.collect()
    }

    /// On KDE, where that takes no more than a file.
    pub async fn locked() {
        if !is_kde() {
            return;
        }
        nothing();
        let before = look();
        let file = "/etc/xdg/kioslaverc";
        let lock = format!("printf '[Proxy Settings][$i]\\nProxyType=0\\n' > {file}");
        run("sudo", &["sh", "-c", &lock]);
        let core = Core::open();
        let wish = ProxyWish {
            port: core.port(),
            bypass: usual_list(),
        };
        let told = proxy::take_over(wish).await;
        run("sudo", &["rm", file]);
        let failure = told.expect_err("it cannot be written");
        assert_eq!(failure.kind, FailureKind::ManagedByAdmin);
        assert_eq!(look(), before);
    }

    const LOGIND: &str = "org.freedesktop.login1";

    /// Before any other thread can look at the environment.
    pub fn pretend_a_system_bus() {
        let address = run("dbus-daemon", &["--session", "--fork", "--print-address"]);
        // SAFETY: there is only this thread yet.
        unsafe { std::env::set_var("DBUS_SYSTEM_BUS_ADDRESS", address.trim()) };
    }

    /// Plays logind: gives out something to hold the shutdown back with, tells of the
    /// shutdown, and waits until that is let go of.
    pub async fn a_shutdown() {
        a_proxy();
        let before = look();
        let logind = bus::system().await.expect("the bus");
        logind.request_name(LOGIND).await.expect("the name");
        let asked = zbus::MatchRule::builder()
            .msg_type(zbus::message::Type::MethodCall)
            .member("Inhibit")
            .build()
            .expect("the rule");
        let mut asked = zbus::MessageStream::for_match_rule(asked, &logind, None)
            .await
            .expect("the calls");
        let core = Core::open();
        core.take_over().await;
        let call = asked.next().await.expect("a call").expect("a good one");
        let (what, who, _, mode): (String, String, String, String) =
            call.body().deserialize().expect("what is wanted");
        assert_eq!((&*what, &*mode), ("shutdown", "delay"));
        println!("  {who} holds the shutdown back");
        let (mut held, given) = std::io::pipe().expect("a pipe");
        let given = zbus::Fd::from(std::os::fd::OwnedFd::from(given));
        logind
            .reply(&call.header(), &given)
            .await
            .expect("the answer");
        drop(given);
        let begun = Instant::now();
        logind
            .emit_signal(
                None::<()>,
                "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager",
                "PrepareForShutdown",
                &true,
            )
            .await
            .expect("the signal");
        let end = tokio::task::spawn_blocking(move || std::io::Read::read(&mut held, &mut [0]));
        let end = tokio::time::timeout(Duration::from_secs(5), end).await;
        assert!(matches!(end, Ok(Ok(Ok(0)))), "{end:?}");
        println!("  let go after {:.1?}", begun.elapsed());
        assert!(begun.elapsed() < Duration::from_secs(1));
        assert_eq!(look(), before);
        proxy::set_leaving(None);
        nothing();
    }

    pub async fn one_change() {
        nothing();
        let rule = zbus::MatchRule::builder()
            .interface("ca.desrt.dconf.Writer")
            .member("Notify")
            .build()
            .expect("the rule");
        let connection = bus::session().await.expect("the bus");
        let mut changes = zbus::MessageStream::for_match_rule(rule, &connection, None)
            .await
            .expect("the changes");
        let core = Core::open();
        core.take_over().await;
        let mut seen = Vec::new();
        let soon = Duration::from_millis(300);
        while let Ok(Some(Ok(change))) = tokio::time::timeout(soon, changes.next()).await {
            let body = change.body();
            let (folder, keys, _): (String, Vec<String>, String) =
                body.deserialize().expect("what changed");
            seen.push((folder, keys.len()));
        }
        assert_eq!(seen, [("/system/proxy/".to_owned(), 8)]);
        restore().await;
    }
}
