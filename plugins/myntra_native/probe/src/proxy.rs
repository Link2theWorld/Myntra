//! Ends Myntra in every way there is while a browser keeps asking for pages, and counts
//! the requests that got out around the proxy. None may, as long as the user wants to
//! be connected.
//!
//! The stage has to be built from `lib/scenes/proxy.dart`.

use std::io::{BufRead, BufReader, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::Value;

use crate::Check;
use crate::stage::command;

pub const CHECKS: &[Check] = &[
    ("a browser that never gets around it", never_around),
    ("a browser that is opened later", opened_later),
    ("twenty deaths", twenty_deaths),
    ("two deaths in a minute ask the user", two_deaths),
    ("the watcher dies as well", the_watcher_too),
    ("killed on the way there and back", killed_on_the_way),
    #[cfg(target_os = "linux")]
    ("with the desktop it all goes", the_desktop_goes),
    ("an installer is not disturbed", an_installer),
    #[cfg(windows)]
    ("another administrator takes it away", another_administrator),
    ("two hundred clicks", two_hundred_clicks),
    ("the watcher is small", a_small_watcher),
];

/// Below those that a system gives to connections on their way out.
const DOOR: u16 = 17811;
const WEB: u16 = 17813;
const WATCH: &str = "--watch-system-proxy";
/// From the death of Myntra until the next one answers.
const SOON: Duration = Duration::from_secs(2);

/// Myntra, whichever process it is at the moment, and the computer as it was before.
struct Myntra {
    before: Vec<String>,
    pid: u32,
}

impl Myntra {
    fn start() -> Self {
        assert!(watchers().is_empty(), "from the last check");
        let before = look();
        open();
        let mut myntra = Self { before, pid: 0 };
        myntra.comes_back(Duration::from_secs(30));
        myntra
    }

    fn connected() -> Self {
        let myntra = Self::start();
        assert_eq!(ask("proxy.connect"), Ok("done".into()));
        assert!(is_ours(), "{:#?}", look());
        myntra
    }

    /// Another process than before answers.
    fn comes_back(&mut self, patience: Duration) -> Duration {
        let begun = Instant::now();
        while begun.elapsed() < patience {
            if let Ok(pid) = ask("proxy.pid")
                && pid != self.pid
            {
                self.pid = pid.as_u64().unwrap_or_default() as u32;
                return begun.elapsed();
            }
            thread::sleep(Duration::from_millis(10));
        }
        panic!("Myntra does not come back: {:#?}", diagnosis());
    }

    fn die(&self) {
        kill(self.pid);
    }

    /// As if the last time had been a minute earlier. `PROXY_REAL_TIME` waits for it.
    fn a_minute_passes(&self) {
        if std::env::var_os("PROXY_REAL_TIME").is_some() {
            thread::sleep(Duration::from_secs(61));
        } else {
            ask(r#"proxy.age {"seconds":61}"#).expect("the record");
        }
    }

    /// Disconnects and leaves, and then nothing of it may be left.
    fn leave(self) {
        let told = ask("proxy.restore").expect("it is put back");
        assert!(["done", "nothingToDo"].contains(&told.as_str().unwrap_or_default()));
        self.is_as_before();
        let _ = ask("proxy.exit");
        eventually("the end of it", || {
            !is_alive(self.pid) && watchers().is_empty()
        });
    }

    fn is_as_before(&self) {
        let now = look();
        assert!(now == self.before, "{:#?}\n{now:#?}", self.before);
    }
}

impl Drop for Myntra {
    fn drop(&mut self) {
        if thread::panicking() {
            println!("  {:#?}", diagnosis());
            picture("failed");
            let _ = command(&[WATCH, "stop"]).status();
            kill(self.pid);
            let _ = command(&["--clear-stale-proxy"]).status();
        }
    }
}

fn diagnosis() -> (Result<Value, String>, Vec<u32>, usize, Vec<String>) {
    (ask("proxy.found"), watchers(), around(), look())
}

fn open() {
    open_on(&mut command(&[]));
}

fn open_on(command: &mut Command) {
    let stage = command.stdin(Stdio::null()).stdout(Stdio::null()).spawn();
    let mut stage = stage.expect("the stage starts");
    thread::spawn(move || stage.wait());
}

/// One order, over a line of its own.
fn ask(order: &str) -> Result<Value, String> {
    let lost = |error: std::io::Error| error.to_string();
    let mut line = TcpStream::connect_timeout(
        &(Ipv4Addr::LOCALHOST, DOOR).into(),
        Duration::from_millis(200),
    )
    .map_err(lost)?;
    line.set_read_timeout(Some(Duration::from_secs(20)))
        .map_err(lost)?;
    writeln!(line, "{order}").map_err(lost)?;
    answer(&mut BufReader::new(line))
}

fn answer(line: &mut impl BufRead) -> Result<Value, String> {
    let mut text = String::new();
    line.read_line(&mut text)
        .map_err(|error| error.to_string())?;
    let answer: Value = serde_json::from_str(&text).map_err(|error| error.to_string())?;
    match answer["failure"].as_str() {
        Some(code) => Err(format!("{code} {}", answer["detail"])),
        None => Ok(answer["ok"].clone()),
    }
}

fn number(order: &str) -> usize {
    let number = ask(order).ok().and_then(|number| number.as_u64());
    number.unwrap_or_default() as usize
}

fn eventually(what: &str, is_so: impl FnMut() -> bool) -> Duration {
    within(Duration::from_secs(20), what, is_so)
}

fn within(patience: Duration, what: &str, mut is_so: impl FnMut() -> bool) -> Duration {
    let begun = Instant::now();
    while !is_so() {
        let waited = begun.elapsed();
        assert!(waited < patience, "never came true: {what}");
        thread::sleep(Duration::from_millis(20));
    }
    begun.elapsed()
}

static AROUND: AtomicUsize = AtomicUsize::new(0);
static IN_THE_HOUSE: AtomicUsize = AtomicUsize::new(0);

const PAGE: &str = "<script>
const ask = (url) => fetch(url + '?' + Math.random(), {
  mode: 'no-cors', cache: 'no-store', signal: AbortSignal.timeout(400),
}).catch(() => {});
const pause = (time) => new Promise((done) => setTimeout(done, time));
const forever = async (url, time) => { for (;;) { await ask(url); await pause(time); } };
for (let at = 0; at < 4; at++) forever('http://outside.example:17813/tick', 5);
forever('http://192.168.77.77:17813/house', 100);
</script>";

/// What the browser reaches when it does not go through the proxy.
fn serve_the_web() {
    let door = TcpListener::bind((Ipv4Addr::LOCALHOST, WEB)).expect("a port for the web");
    thread::spawn(move || {
        for line in door.incoming().flatten() {
            thread::spawn(move || {
                let mut first = String::new();
                let _ = BufReader::new(&line).read_line(&mut first);
                let mut body = "";
                if first.contains("/tick") {
                    AROUND.fetch_add(1, Ordering::SeqCst);
                } else if first.contains("/house") {
                    IN_THE_HOUSE.fetch_add(1, Ordering::SeqCst);
                } else if first.contains("/page") {
                    body = PAGE;
                }
                let _ = write!(
                    &line,
                    "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\
                     Content-Length: {}\r\n\r\n{body}",
                    body.len()
                );
            });
        }
    });
}

/// Chrome without a window, which reads the settings of the system like any other.
struct Browser {
    program: Child,
    folder: PathBuf,
    has_mode: bool,
}

impl Browser {
    /// Before Myntra comes. On KDE it is Chrome that listens for changes only if there
    /// was a mode when it was opened.
    fn open() -> Self {
        set_mode_of_kde(Some("0"));
        let mut browser = Self::start();
        browser.has_mode = true;
        // The first one on a computer takes its time.
        let patience = Duration::from_secs(60);
        within(patience, "a request without the proxy", || around() > 5);
        browser
    }

    fn start() -> Self {
        static WEB: std::sync::Once = std::sync::Once::new();
        WEB.call_once(serve_the_web);
        let program = if cfg!(target_os = "macos") {
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
        } else if cfg!(windows) {
            r"C:\Program Files\Google\Chrome\Application\chrome.exe"
        } else {
            "google-chrome"
        };
        let folder = std::env::temp_dir().join(format!("browser-{}", std::process::id()));
        let program = Command::new(program)
            .arg(format!("--user-data-dir={}", folder.display()))
            .args([
                "--headless=new",
                "--no-first-run",
                "--no-sandbox",
                "--disable-background-networking",
                "--disable-sync",
                "--password-store=basic",
                "--host-resolver-rules=MAP * 127.0.0.1",
                "http://127.0.0.1:17813/page",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("a browser");
        AROUND.store(0, Ordering::SeqCst);
        IN_THE_HOUSE.store(0, Ordering::SeqCst);
        Self {
            program,
            folder,
            has_mode: false,
        }
    }

    /// Every request goes through the proxy from now on.
    fn goes_through(&self) {
        let begun = Instant::now();
        eventually("a request through the proxy", || {
            number("proxy.served") > 20
        });
        let mut last = around();
        eventually("no more requests around it", || {
            thread::sleep(Duration::from_millis(700));
            last == std::mem::replace(&mut last, around())
        });
        println!(
            "  the browser has changed over after {:.1?}",
            begun.elapsed()
        );
        AROUND.store(0, Ordering::SeqCst);
    }
}

impl Drop for Browser {
    fn drop(&mut self) {
        let _ = self.program.kill();
        let _ = self.program.wait();
        let _ = std::fs::remove_dir_all(&self.folder);
        if self.has_mode {
            set_mode_of_kde(None);
        }
    }
}

fn set_mode_of_kde(mode: Option<&str>) {
    if std::env::var("XDG_CURRENT_DESKTOP").is_ok_and(|name| name == "KDE") {
        let place = ["--file", "kioslaverc", "--group", "Proxy Settings", "--key"];
        let what = ["ProxyType", mode.unwrap_or("--delete")];
        run("kwriteconfig6", &[&place[..], &what].concat());
    }
}

fn around() -> usize {
    AROUND.load(Ordering::SeqCst)
}

/// The Core breaks off, and comes back. The house is always reached directly.
fn never_around() {
    let browser = Browser::open();
    let myntra = Myntra::connected();
    browser.goes_through();
    IN_THE_HOUSE.store(0, Ordering::SeqCst);
    for _ in 0..3 {
        ask("proxy.close").expect("the Core is gone");
        assert!(is_ours());
        thread::sleep(Duration::from_secs(1));
        assert_eq!(ask("proxy.connect"), Ok("done".into()));
        let served = number("proxy.served");
        eventually("requests once more", || {
            number("proxy.served") > served + 20
        });
    }
    assert_eq!(around(), 0, "requests without the proxy");
    eventually("the house, directly", || {
        IN_THE_HOUSE.load(Ordering::SeqCst) > 5
    });
    let hosts = ask("proxy.hosts").expect("the hosts").to_string();
    assert!(!hosts.contains("192.168"), "{hosts}");
    myntra.leave();
    eventually("requests without the proxy", || around() > 20);
}

/// It has to notice as well that the proxy is gone.
fn opened_later() {
    let myntra = Myntra::connected();
    let browser = Browser::start();
    browser.goes_through();
    assert_eq!(around(), 0, "requests without the proxy");
    myntra.leave();
    let took = eventually("requests without the proxy", || around() > 20);
    println!("  online without Myntra after {took:.1?}");
}

fn twenty_deaths() {
    let browser = Browser::open();
    let mut myntra = Myntra::connected();
    browser.goes_through();
    let held = look();
    let mut slowest = Duration::ZERO;
    for death in 0..20 {
        myntra.die();
        let took = myntra.comes_back(Duration::from_secs(20));
        slowest = slowest.max(took);
        assert!(took < SOON, "death {death}: {took:?}");
        assert!(look() == held, "{held:#?}\n{:#?}", look());
        let found = ask("proxy.found").expect("what it found");
        assert!(found.to_string().contains("held after"), "{found}");
        eventually("the browser again", || number("proxy.served") > 20);
        assert_eq!(watchers().len(), 1);
        myntra.a_minute_passes();
    }
    assert_eq!(around(), 0, "requests without the proxy");
    println!("  back after {slowest:.1?} at the latest");
    myntra.leave();
}

fn two_deaths() {
    let browser = Browser::open();
    let mut myntra = Myntra::connected();
    browser.goes_through();
    let held = look();
    for answer in [dialog::AGAIN, dialog::ONLINE] {
        myntra.die();
        if answer == dialog::AGAIN {
            myntra.comes_back(Duration::from_secs(20));
            myntra.die();
        }
        let took = eventually("the question", dialog::is_there);
        println!("  the question comes after {took:.1?}");
        picture(answer);
        thread::sleep(Duration::from_secs(2));
        assert!(ask("proxy.pid").is_err(), "it was opened all the same");
        assert!(look() == held);
        assert_eq!(around(), 0, "requests without the proxy");
        dialog::press(answer);
        if answer == dialog::AGAIN {
            myntra.comes_back(Duration::from_secs(20));
            assert!(look() == held);
        }
    }
    eventually("the settings as they were", || look() == myntra.before);
    eventually("the end of the watcher", || watchers().is_empty());
    eventually("requests without the proxy", || around() > 20);
}

fn the_watcher_too() {
    let browser = Browser::open();
    let mut myntra = Myntra::connected();
    browser.goes_through();
    let held = look();
    for _ in 0..3 {
        for watcher in watchers() {
            kill(watcher);
        }
        myntra.die();
        thread::sleep(Duration::from_secs(1));
        assert!(ask("proxy.pid").is_err());
        assert!(look() == held);
        open();
        myntra.comes_back(Duration::from_secs(20));
        assert!(look() == held);
        eventually("the browser again", || number("proxy.served") > 20);
    }
    assert_eq!(around(), 0, "requests without the proxy");
    myntra.leave();
}

/// The order is on its way when the end comes, sooner or later each time.
fn killed_on_the_way() {
    let mut myntra = Myntra::start();
    let (mut finished, mut went_on) = (0, 0);
    for round in 0..40_u64 {
        let (order, has_watcher) = [
            ("proxy.restore", true),
            ("proxy.restore", false),
            ("proxy.connect", true),
            ("proxy.connect", false),
        ][round as usize % 4];
        if order == "proxy.restore" {
            assert_eq!(ask("proxy.connect"), Ok("done".into()));
        }
        let seen = watchers();
        let mut line = TcpStream::connect((Ipv4Addr::LOCALHOST, DOOR)).expect("the stage");
        writeln!(line, "{order}").expect("the stage listens");
        thread::sleep(Duration::from_millis(round * 37 % 100));
        if !has_watcher {
            seen.into_iter().chain(watchers()).for_each(kill);
        }
        myntra.die();
        thread::sleep(Duration::from_millis(1500));
        // A watcher that is still there has opened it, and waits for it to end.
        if watchers().is_empty() {
            open();
        }
        myntra.comes_back(Duration::from_secs(20));
        let found = ask("proxy.found").expect("what it found").to_string();
        if found.contains("notHeld") {
            myntra.is_as_before();
            finished += 1;
        } else {
            assert!(is_ours(), "{found}: {:#?}", look());
            assert_eq!(ask("proxy.restore"), Ok("done".into()));
            myntra.is_as_before();
            went_on += 1;
        }
    }
    println!("  put back {finished} times, went on {went_on} times");
    myntra.leave();
}

/// As when the user logs out. Myntra dies of it, and nobody is there to open it for.
#[cfg(target_os = "linux")]
fn the_desktop_goes() {
    let mut screen = Command::new("Xvfb").arg(":98").spawn().expect("a screen");
    eventually("the screen", || {
        PathBuf::from("/tmp/.X11-unix/X98").exists()
    });
    let before = look();
    let mut myntra = Myntra { before, pid: 0 };
    open_on(command(&[]).env("DISPLAY", ":98"));
    myntra.comes_back(Duration::from_secs(20));
    assert_eq!(ask("proxy.connect"), Ok("done".into()));
    screen.kill().expect("the screen goes");
    screen.wait().expect("the screen is gone");
    let took = eventually("the settings as they were", || look() == myntra.before);
    println!("  put back {took:.1?} after the desktop went");
    eventually("the end of both", || {
        !is_alive(myntra.pid) && watchers().is_empty()
    });
}

fn an_installer() {
    let myntra = Myntra::connected();
    let stop = command(&[WATCH, "stop"]).status().expect("it runs");
    assert!(stop.success());
    assert!(watchers().is_empty());
    myntra.die();
    thread::sleep(Duration::from_secs(3));
    assert!(ask("proxy.pid").is_err(), "the watcher has opened it");
    assert!(is_ours());
    for _ in 0..2 {
        let begun = Instant::now();
        let clear = command(&["--clear-stale-proxy"]).status().expect("it runs");
        println!("  cleared in {:.1?}", begun.elapsed());
        assert!(clear.success());
        myntra.is_as_before();
    }
}

/// Who uses the computer has no rights, and an administrator with an account of their own
/// takes Myntra off it.
#[cfg(windows)]
fn another_administrator() {
    let myntra = Myntra::connected();
    assert!(
        command(&[WATCH, "stop"])
            .status()
            .is_ok_and(|end| end.success())
    );
    myntra.die();
    eventually("the end of it", || !is_alive(myntra.pid));
    let code = windows::run_as_administrator(&["--clear-stale-proxy"]);
    assert_eq!(code, "0");
    myntra.is_as_before();
}

/// Nobody waits for an answer before the next click.
fn two_hundred_clicks() {
    let myntra = Myntra::start();
    let line = TcpStream::connect((Ipv4Addr::LOCALHOST, DOOR)).expect("the stage");
    let mut answers = BufReader::new(line.try_clone().expect("a second end"));
    let mut dice: u32 = 7;
    for _ in 0..200 {
        dice = dice.wrapping_mul(1_103_515_245).wrapping_add(12_345);
        let order = match dice >> 16 & 3 {
            0 => r#"proxy.connect {"port":17812}"#,
            1 => r#"proxy.connect {"port":47814}"#,
            2 => "proxy.restore",
            _ => "proxy.inspect",
        };
        writeln!(&line, "{order}").expect("the stage listens");
        thread::sleep(Duration::from_millis(u64::from(dice >> 20 & 15)));
    }
    let begun = Instant::now();
    for _ in 0..200 {
        answer(&mut answers).expect("an answer");
    }
    println!(
        "  the last answer comes {:.1?} after the last click",
        begun.elapsed()
    );
    assert_eq!(ask("proxy.connect"), Ok("done".into()));
    assert!(is_ours());
    assert_eq!(watchers().len(), 1);
    myntra.leave();
}

fn a_small_watcher() {
    let myntra = Myntra::connected();
    thread::sleep(Duration::from_secs(1));
    let watcher = watchers()[0];
    let (memory, work) = (memory_of(watcher), work_of(watcher));
    thread::sleep(Duration::from_secs(10));
    let more = work_of(watcher) - work;
    println!(
        "  {:.1} MB of its own, {more:.1?} of work in 10 seconds",
        memory as f64 / 1e6
    );
    assert!(memory < 10_000_000);
    assert!(more < Duration::from_millis(10));
    myntra.leave();
}

fn run(program: &str, arguments: &[&str]) -> String {
    let output = Command::new(program).args(arguments).output();
    let output = output.unwrap_or_else(|error| panic!("{program}: {error}"));
    String::from_utf8_lossy(&output.stdout).into_owned()
}

/// Of all who can be told from outside that they wait for a Myntra.
#[cfg(unix)]
fn watchers() -> Vec<u32> {
    let list = run("ps", &["-axo", "pid=,stat=,args="]);
    let watchers = list.lines().filter(|line| {
        let state = line.split_whitespace().nth(1).unwrap_or_default();
        line.contains(WATCH) && !state.starts_with('Z')
    });
    watchers
        .filter_map(|line| line.split_whitespace().next()?.parse().ok())
        .collect()
}

#[cfg(unix)]
fn kill(pid: u32) {
    if pid > 1 {
        // SAFETY: a signal to one process.
        unsafe { libc::kill(pid as i32, libc::SIGKILL) };
    }
}

#[cfg(unix)]
fn is_alive(pid: u32) -> bool {
    let state = run("ps", &["-o", "stat=", "-p", &pid.to_string()]);
    !state.trim().is_empty() && !state.trim().starts_with('Z')
}

fn picture(name: &str) {
    let Some(folder) = std::env::var_os("PROXY_PICTURES").map(PathBuf::from) else {
        return;
    };
    let _ = std::fs::create_dir_all(&folder);
    let path = folder.join(format!("{name}.png")).display().to_string();
    if cfg!(target_os = "macos") {
        run("screencapture", &["-x", &path]);
    } else if cfg!(windows) {
        let script = format!(
            "Add-Type -AssemblyName System.Windows.Forms, System.Drawing;\
             $area = [Windows.Forms.Screen]::PrimaryScreen.Bounds;\
             $picture = New-Object Drawing.Bitmap $area.Width, $area.Height;\
             [Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $area.Size);\
             $picture.Save('{path}')"
        );
        run("powershell", &["-NoProfile", "-Command", &script]);
    } else {
        run("import", &["-window", "root", &path]);
    }
}

#[cfg(target_os = "macos")]
use mac::{dialog, is_ours, look, memory_of, work_of};

#[cfg(target_os = "macos")]
mod mac {
    use super::*;

    pub fn look() -> Vec<String> {
        let list = run("networksetup", &["-listallnetworkservices"]);
        let mut all = vec![run("scutil", &["--proxy"])];
        for service in list.lines().skip(1) {
            for what in [
                "webproxy",
                "securewebproxy",
                "socksfirewallproxy",
                "autoproxyurl",
                "proxyautodiscovery",
                "proxybypassdomains",
            ] {
                let now = run("networksetup", &[&format!("-get{what}"), service]);
                all.push(format!(
                    "{service} {what} {}",
                    now.replace('\n', " ").trim()
                ));
            }
        }
        all
    }

    pub fn is_ours() -> bool {
        let now = run("scutil", &["--proxy"]);
        ["HTTP", "HTTPS", "SOCKS"].iter().all(|name| {
            now.contains(&format!("{name}Enable : 1"))
                && now.contains(&format!("{name}Port : 17812"))
                && now.contains(&format!("{name}Proxy : 127.0.0.1"))
        })
    }

    fn usage(pid: u32) -> libc::rusage_info_v4 {
        // SAFETY: plain numbers, for which zero is valid, and as many as are asked for.
        unsafe {
            let mut usage: libc::rusage_info_v4 = std::mem::zeroed();
            let failed =
                libc::proc_pid_rusage(pid as i32, libc::RUSAGE_INFO_V4, (&raw mut usage).cast());
            assert_eq!(failed, 0);
            usage
        }
    }

    pub fn memory_of(pid: u32) -> u64 {
        usage(pid).ri_phys_footprint
    }

    pub fn work_of(pid: u32) -> Duration {
        let usage = usage(pid);
        Duration::from_nanos(usage.ri_user_time + usage.ri_system_time)
    }

    pub mod dialog {
        use super::*;

        pub const AGAIN: &str = "Open Again";
        pub const ONLINE: &str = "Go Online Directly";

        fn tell(what: &str) -> String {
            let script = format!(
                "tell application \"System Events\" to tell process \
                 \"UserNotificationCenter\" to {what}"
            );
            run("osascript", &["-e", &script])
        }

        pub fn is_there() -> bool {
            tell("get name of every button of window 1").contains(AGAIN)
        }

        pub fn press(button: &str) {
            tell(&format!("click button \"{button}\" of window 1"));
        }
    }
}

#[cfg(target_os = "linux")]
use linux::{dialog, is_ours, look, memory_of, work_of};

#[cfg(target_os = "linux")]
mod linux {
    use super::*;

    fn is_kde() -> bool {
        std::env::var("XDG_CURRENT_DESKTOP").is_ok_and(|name| name == "KDE")
    }

    fn kde() -> String {
        let folder = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from);
        let home = || PathBuf::from(std::env::var_os("HOME").expect("a home")).join(".config");
        let file = folder.unwrap_or_else(home).join("kioslaverc");
        std::fs::read_to_string(file).unwrap_or_default()
    }

    pub fn look() -> Vec<String> {
        let mut lines: Vec<_> = kde().lines().map(str::to_owned).collect();
        lines.sort();
        lines.push(run("dconf", &["dump", "/system/proxy/"]));
        lines
    }

    pub fn is_ours() -> bool {
        let settings = run("dconf", &["dump", "/system/proxy/"]);
        let is_set = |place: &str| place.matches("17812").count() == 3;
        let kde = kde();
        settings.contains("mode='manual'")
            && is_set(&settings)
            && (!is_kde() || kde.contains("ProxyType=1") && is_set(&kde))
    }

    /// What is in memory for it alone.
    pub fn memory_of(pid: u32) -> u64 {
        let all = std::fs::read_to_string(format!("/proc/{pid}/smaps_rollup")).expect("its memory");
        let private = all.lines().filter(|line| line.starts_with("Private_"));
        let sizes = private.filter_map(|line| line.split_whitespace().nth(1)?.parse::<u64>().ok());
        sizes.sum::<u64>() * 1024
    }

    pub fn work_of(pid: u32) -> Duration {
        let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).expect("its work");
        let (_, after_name) = stat.rsplit_once(')').expect("a name");
        let fields: Vec<_> = after_name.split_whitespace().collect();
        let ticks = |at: usize| fields[at].parse::<u64>().expect("a number");
        Duration::from_millis((ticks(11) + ticks(12)) * 10)
    }

    pub mod dialog {
        use super::*;

        pub const AGAIN: &str = "Open Again";
        pub const ONLINE: &str = "Go Online Directly";

        fn window() -> String {
            let found = run(
                "xdotool",
                &["search", "--onlyvisible", "--name", "^Myntra Stage$"],
            );
            found.lines().next().unwrap_or_default().to_owned()
        }

        pub fn is_there() -> bool {
            !window().is_empty()
        }

        /// The first button has the keys to begin with.
        pub fn press(button: &str) {
            run("xdotool", &["windowactivate", "--sync", &window()]);
            let keys: &[&str] = if button == AGAIN {
                &["Return"]
            } else {
                &["Left", "Return"]
            };
            for key in keys {
                run("xdotool", &["key", key]);
                thread::sleep(Duration::from_millis(100));
            }
        }
    }
}

#[cfg(windows)]
use windows::{dialog, is_alive, is_ours, kill, look, memory_of, watchers, work_of};

#[cfg(windows)]
mod windows {
    use super::*;

    use windows_sys::Win32::Foundation::{CloseHandle, WAIT_TIMEOUT};
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_SYNCHRONIZE, PROCESS_TERMINATE, TerminateProcess, WaitForSingleObject,
    };

    const KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings";

    fn value(name: &str) -> String {
        let all = run("reg", &["query", KEY]);
        let line = all.lines().find(|line| line.trim().starts_with(name));
        let words = line.map(|line| line.split_whitespace().skip(2).collect::<Vec<_>>());
        words.unwrap_or_default().join(" ")
    }

    /// The second number of a connection counts how often it was written.
    pub fn look() -> Vec<String> {
        let names = [
            "ProxyEnable",
            "ProxyServer",
            "ProxyOverride",
            "AutoConfigURL",
        ];
        let plain = names.map(|name| format!("{name} {}", value(name)));
        let connections = run("reg", &["query", &format!(r"{KEY}\Connections")]);
        let connections = connections.lines().filter_map(|line| {
            let (name, content) = line.split_once("REG_BINARY")?;
            let content = content.trim();
            let (head, rest) = (content.get(..8)?, content.get(16..)?);
            Some(format!("{} {head} {rest}", name.trim()))
        });
        plain.into_iter().chain(connections).collect()
    }

    pub fn is_ours() -> bool {
        value("ProxyEnable") == "0x1" && value("ProxyServer") == "127.0.0.1:17812"
    }

    fn powershell(script: &str) -> String {
        run("powershell", &["-NoProfile", "-Command", script])
    }

    pub fn watchers() -> Vec<u32> {
        let list = powershell(
            "Get-CimInstance Win32_Process -Filter \"Name = 'myntra_stage.exe'\" | \
             Where-Object CommandLine -Match '--watch-system-proxy' | \
             ForEach-Object ProcessId",
        );
        list.lines()
            .filter_map(|line| line.trim().parse().ok())
            .collect()
    }

    /// The account that is always an administrator in full. It has a password only from
    /// now on, which nobody gets to know, on a computer that is thrown away.
    pub fn run_as_administrator(arguments: &[&str]) -> String {
        let program = std::env::var("STAGE_APP").expect("the program");
        let script = format!(
            "$ErrorActionPreference = 'Stop';\
             $word = ConvertTo-SecureString ([guid]::NewGuid().ToString() + 'aA1!') -AsPlainText -Force;\
             Set-LocalUser -Name Administrator -Password $word;\
             Enable-LocalUser -Name Administrator;\
             $who = New-Object Management.Automation.PSCredential 'Administrator', $word;\
             $run = Start-Process '{program}' -ArgumentList '{}' -Credential $who \
               -WorkingDirectory C:\\ -PassThru;\
             $null = $run.Handle;\
             $null = $run.WaitForExit(30000);\
             $run.ExitCode;\
             Disable-LocalUser -Name Administrator",
            arguments.join(" ")
        );
        powershell(&script).trim().to_owned()
    }

    pub fn kill(pid: u32) {
        // SAFETY: the handle is checked, and closed once.
        unsafe {
            let process = OpenProcess(PROCESS_TERMINATE, 0, pid);
            if !process.is_null() {
                TerminateProcess(process, 1);
                CloseHandle(process);
            }
        }
    }

    pub fn is_alive(pid: u32) -> bool {
        // SAFETY: the handle is checked, and closed once.
        unsafe {
            let process = OpenProcess(PROCESS_SYNCHRONIZE, 0, pid);
            if process.is_null() {
                return false;
            }
            let is_alive = WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
            CloseHandle(process);
            is_alive
        }
    }

    pub fn memory_of(pid: u32) -> u64 {
        let about = format!("(Get-Process -Id {pid}).PrivateMemorySize64");
        powershell(&about).trim().parse().expect("its memory")
    }

    pub fn work_of(pid: u32) -> Duration {
        let about = format!("(Get-Process -Id {pid}).TotalProcessorTime.TotalMilliseconds");
        let time: f64 = powershell(&about).trim().parse().expect("its work");
        Duration::from_secs_f64(time / 1000.0)
    }

    pub mod dialog {
        use windows_sys::Win32::Foundation::HWND;
        use windows_sys::Win32::UI::WindowsAndMessaging::{
            FindWindowW, IsWindowVisible, SendMessageW, WM_USER,
        };

        pub const AGAIN: &str = "Open Again";
        pub const ONLINE: &str = "Go Online Directly";
        const CLICK_BUTTON: u32 = WM_USER + 102;

        fn window() -> HWND {
            let text = |text: &str| text.encode_utf16().chain([0]).collect::<Vec<_>>();
            let (class, title) = (text("#32770"), text("Myntra Stage"));
            // SAFETY: both end in a nul and outlive the call.
            unsafe { FindWindowW(class.as_ptr(), title.as_ptr()) }
        }

        pub fn is_there() -> bool {
            // SAFETY: a window that is not there is not visible.
            unsafe { IsWindowVisible(window()) != 0 }
        }

        pub fn press(button: &str) {
            let id = if button == AGAIN { 101 } else { 102 };
            // SAFETY: plain numbers.
            unsafe { SendMessageW(window(), CLICK_BUTTON, id, 0) };
        }
    }
}
