//! On X11 there is no tray, and one that is played here comes and goes as a desktop
//! does. GNOME and KDE show their own.

use std::collections::HashMap;
use std::future::poll_fn;
use std::pin::pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Mutex};
use std::thread::sleep;
use std::time::{Duration, Instant};

use serde_json::json;
use tokio::sync::mpsc::{UnboundedSender, unbounded_channel};
use x11rb::connection::Connection as _;
use x11rb::protocol::xproto::{ConnectionExt, ImageFormat};
use zbus::export::futures_core::Stream;
use zbus::export::serde::Serialize;
use zbus::object_server::SignalEmitter;
use zbus::{Connection, MessageStream, OwnedVariant, Variant};

use super::*;
use crate::Check;
use crate::hand::{self, Button, Place};
use crate::look::{Desktop, evaluate_in_gnome};
use crate::stage::eventually;

pub const CHECKS: &[Check] = &[
    ("without a tray there is nowhere to hide", no_tray),
    ("a tray that comes late gets the icon", late_tray),
    ("the item says all a desktop asks for", item_says_all),
    ("a click comes through, a busy interface or not", clicks),
    (
        "a menu that is open means what it shows",
        old_menu_keeps_its_word,
    ),
    ("only what changed is told, and once", changes_are_told),
    ("it is back when the shell is", shell_starts_again),
    ("with nothing to do nothing wakes up", nothing_wakes_up),
    ("nothing is left behind", leaves_nothing),
    ("without a bus it says so and goes on", no_bus),
    ("the desktop shows it", desktop_shows_it),
    (
        "the desktop's tray can go and come",
        desktop_tray_goes_and_comes,
    ),
];

const WATCHER: &str = "org.kde.StatusNotifierWatcher";
const WATCHER_PATH: &str = "/StatusNotifierWatcher";
const ITEM: &str = "org.kde.StatusNotifierItem";
const MENU: &str = "com.canonical.dbusmenu";
const SOON: Duration = Duration::from_secs(5);

/// Runs on a thread of its own until it is dropped, as a program would.
struct Watcher {
    items: Arc<Mutex<Vec<String>>>,
    has_host: Arc<AtomicBool>,
    /// Whether there is a host. Without the sender the watcher ends.
    orders: Option<UnboundedSender<bool>>,
    thread: Option<std::thread::JoinHandle<()>>,
}

struct Served {
    items: Arc<Mutex<Vec<String>>>,
    has_host: Arc<AtomicBool>,
}

#[zbus::interface(name = "org.kde.StatusNotifierWatcher")]
impl Served {
    fn register_status_notifier_item(&self, service: String) {
        self.items.lock().expect("the items").push(service);
    }

    #[zbus(property)]
    fn is_status_notifier_host_registered(&self) -> bool {
        self.has_host.load(Ordering::SeqCst)
    }

    #[zbus(signal)]
    async fn status_notifier_host_registered(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;

    #[zbus(signal)]
    async fn status_notifier_host_unregistered(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;
}

impl Watcher {
    fn start(has_host: bool) -> Self {
        let items = Arc::new(Mutex::new(Vec::new()));
        let has_host = Arc::new(AtomicBool::new(has_host));
        let (orders, mut ordered) = unbounded_channel();
        let served = Served {
            items: items.clone(),
            has_host: has_host.clone(),
        };
        let (ready, started) = channel();
        let thread = std::thread::spawn(move || {
            wait_for(async {
                let connection = zbus::connection::Builder::session()
                    .serve_at(WATCHER_PATH, served)
                    .name(WATCHER)
                    .build()
                    .await?;
                let emitter = SignalEmitter::new(&connection, WATCHER_PATH)?;
                let _ = ready.send(());
                while let Some(comes) = ordered.recv().await {
                    if comes {
                        Served::status_notifier_host_registered(&emitter).await?;
                    } else {
                        Served::status_notifier_host_unregistered(&emitter).await?;
                    }
                }
                connection.close().await
            });
        });
        started.recv_timeout(SOON).expect("the played tray");
        Self {
            items,
            has_host,
            orders: Some(orders),
            thread: Some(thread),
        }
    }

    fn set_host(&self, is_there: bool) {
        self.has_host.store(is_there, Ordering::SeqCst);
        let orders = self.orders.as_ref().expect("the played tray");
        orders.send(is_there).expect("the played tray");
    }

    fn items(&self) -> Vec<String> {
        self.items.lock().expect("the items").clone()
    }

    fn wait_for_item(&self) -> String {
        eventually("an item", || !self.items().is_empty());
        self.items().remove(0)
    }
}

impl Drop for Watcher {
    fn drop(&mut self) {
        drop(self.orders.take());
        let _ = self.thread.take().map(std::thread::JoinHandle::join);
    }
}

fn wait_for<T>(work: impl Future<Output = zbus::Result<T>>) -> T {
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .expect("a runtime")
        .block_on(work)
        .expect("an answer on the bus")
}

async fn ask<B>(
    to: &str,
    path: &str,
    interface: &str,
    member: &str,
    body: &B,
) -> zbus::Result<zbus::Message>
where
    B: Serialize + zbus::zvariant::DynamicType,
{
    let connection = Connection::session().await?;
    connection
        .call_method(Some(to), path, Some(interface), member, body)
        .await
}

fn is_owned(name: &str) -> bool {
    let bus = "org.freedesktop.DBus";
    wait_for(async {
        let owned = ask(bus, "/org/freedesktop/DBus", bus, "NameHasOwner", &name).await?;
        owned.body().deserialize()
    })
}

fn all_of(item: &str, path: &str, interface: &str) -> HashMap<String, OwnedVariant> {
    wait_for(async {
        let properties = "org.freedesktop.DBus.Properties";
        let all = ask(item, path, properties, "GetAll", &interface).await?;
        all.body().deserialize()
    })
}

type Picture = (i32, i32, Vec<u8>);
type Tip = (String, Vec<Picture>, String, String);

fn tip_of(item: &str) -> String {
    let all = all_of(item, "/StatusNotifierItem", ITEM);
    let tip = all["ToolTip"].try_clone().and_then(TryFrom::try_from);
    let (_, _, text, _): Tip = tip.expect("the text");
    text
}

#[derive(Clone, Debug)]
struct Row {
    number: i32,
    label: String,
    properties: HashMap<String, OwnedVariant>,
    children: Vec<Row>,
}

type Node = (i32, HashMap<String, OwnedVariant>, Vec<OwnedVariant>);

fn layout_of(item: &str) -> (u32, Vec<Row>) {
    fn read((number, properties, children): Node) -> Row {
        let label = properties.get("label").map(text);
        Row {
            number,
            label: label.unwrap_or_default(),
            properties,
            children: children
                .into_iter()
                .map(|child| read(Node::try_from(child).expect("a row")))
                .collect(),
        }
    }
    let (revision, node): (u32, Node) = wait_for(async {
        let all = (0i32, -1i32, Vec::<String>::new());
        let layout = ask(item, "/MenuBar", MENU, "GetLayout", &all).await?;
        layout.body().deserialize()
    });
    (revision, read(node).children)
}

fn text(value: &OwnedVariant) -> String {
    String::try_from(value.try_clone().expect("a copy")).expect("a text")
}

fn click_on(item: &str, number: i32) {
    wait_for(ask(
        item,
        "/MenuBar",
        MENU,
        "Event",
        &(number, "clicked", Variant::from(0i32), 0u32),
    ));
}

fn activate(item: &str, how: &str) {
    wait_for(ask(item, "/StatusNotifierItem", ITEM, how, &(0i32, 0i32)));
}

/// Nothing but the desktop itself shows a tray there.
fn has_its_own() -> bool {
    Desktop::of_wayland().is_some()
}

fn place(stage: &mut Stage) -> String {
    let place = stage.ask("tray.place").expect("the place");
    place.as_str().expect("a name").to_owned()
}

fn wait_for_place(stage: &mut Stage, expected: &str) {
    let end = Instant::now() + SOON;
    while place(stage) != expected {
        assert!(Instant::now() < end, "never {expected}");
        sleep(Duration::from_millis(20));
    }
}

fn push(stage: &mut Stage, picture: &Value) {
    stage.ask(&format!("tray.push {picture}")).expect("pushed");
}

fn no_tray() {
    if has_its_own() {
        return;
    }
    let mut stage = Stage::open(&[]);
    stage.ask("tray.listen").expect("a listener");
    wait_for_place(&mut stage, "absent");
    push(&mut stage, &picture(2, "one", &rows("")));
    let pushed = stage.event("tray.pushed", SOON);
    assert_eq!(pushed["outcome"], "retrying");
}

fn late_tray() {
    if has_its_own() {
        return;
    }
    let mut stage = Stage::open(&[]);
    stage.ask("tray.listen").expect("a listener");
    push(&mut stage, &picture(2, "one", &rows("")));
    stage.event("tray.pushed", SOON);
    let watcher = Watcher::start(false);
    let came = Instant::now();
    let item = watcher.wait_for_item();
    println!("  {item} after {:?}", came.elapsed());
    assert_eq!(place(&mut stage), "absent");
    watcher.set_host(true);
    wait_for_place(&mut stage, "present");
    watcher.set_host(false);
    wait_for_place(&mut stage, "absent");
    assert_eq!(watcher.items().len(), 1);
}

fn with_tray(picture: &Value) -> (Watcher, Stage, String) {
    let watcher = Watcher::start(true);
    let stage = open_with(picture);
    let item = watcher.wait_for_item();
    (watcher, stage, item)
}

fn item_says_all() {
    if has_its_own() {
        return;
    }
    let shown = picture(3, "Myntra - one", &rows("Ctrl+Alt+V"));
    let (_watcher, _stage, item) = with_tray(&shown);
    let all = all_of(&item, "/StatusNotifierItem", ITEM);
    for (name, expected) in [
        ("Category", "ApplicationStatus"),
        ("Id", "myntra-stage"),
        ("Title", "Myntra Stage"),
        ("Status", "Active"),
    ] {
        assert_eq!(text(&all[name]), expected, "{name}");
    }
    assert!(!bool::try_from(&all["ItemIsMenu"]).expect("a flag"));
    let file = text(&all["IconName"]);
    assert!(file.ends_with("/unix/4.0x/status_3.png"), "{file}");
    assert!(std::path::Path::new(&file).is_file());
    let pictures: Vec<Picture> = all["IconPixmap"]
        .try_clone()
        .and_then(TryFrom::try_from)
        .expect("the pictures");
    let [(width, height, points)] = pictures.as_slice() else {
        panic!("one picture");
    };
    assert_eq!((*width, *height, points.len()), (72, 72, 72 * 72 * 4));
    assert_eq!(tip_of(&item), "Myntra - one");

    let (_, rows) = layout_of(&item);
    let labels: Vec<_> = rows.iter().map(|row| row.label.as_str()).collect();
    println!("  {labels:?}");
    let expected = [
        "Show a__b & c",
        "Waiting",
        "Disconnect",
        "",
        "Global",
        "Direct",
        "",
        "More",
        "Exit",
    ];
    assert_eq!(labels, expected);
    assert!(rows[0].properties.contains_key("shortcut"));
    assert!(!bool::try_from(&rows[1].properties["enabled"]).expect("a flag"));
    assert_eq!(text(&rows[3].properties["type"]), "separator");
    let ticks = [4, 5].map(|nth| i32::try_from(&rows[nth].properties["toggle-state"]));
    assert_eq!(ticks, [Ok(1), Ok(0)]);
    assert_eq!(rows[7].children[0].label, "Deep");
}

fn clicks() {
    if has_its_own() {
        return;
    }
    let (_watcher, mut stage, item) = with_tray(&picture(2, "one", &rows("")));
    for how in ["Activate", "SecondaryActivate"] {
        let clicked = Instant::now();
        activate(&item, how);
        stage.event("tray.heard", SOON);
        println!("  {how} took {:?} to the interface", clicked.elapsed());
        expect_heard(&mut stage, &["a click"]);
    }
    comes_back(&mut stage, || activate(&item, "Activate"));
    expect_heard(&mut stage, &["a click"]);
    activate(&item, "ContextMenu");
    expect_heard(&mut stage, &[]);
    stage
        .ask(r#"tray.block {"milliseconds":3000}"#)
        .expect("blocked");
    sleep(Duration::from_millis(400));
    let asked = Instant::now();
    let (_, rows) = layout_of(&item);
    println!(
        "  the menu took {:?} while the interface was busy",
        asked.elapsed()
    );
    assert!(asked.elapsed() < Duration::from_millis(50));
    assert_eq!(rows.len(), 9);
}

fn old_menu_keeps_its_word() {
    if has_its_own() {
        return;
    }
    let (_watcher, mut stage, item) = with_tray(&picture(2, "before", &rows("")));
    let (before, open) = layout_of(&item);
    present(&mut stage, &picture(6, "after", &later_rows()));
    let (after, now) = layout_of(&item);
    assert!(after > before);
    for (label, id, is_still_there) in CLICKS {
        let label = label.replace('_', "__");
        let row = open.iter().find(|row| row.label == label).expect("a row");
        click_on(&item, row.number);
        let expected = [id];
        expect_heard(&mut stage, &expected[..usize::from(is_still_there)]);
    }
    for row in now.iter().filter(|row| row.label == "Reconnect") {
        click_on(&item, row.number);
    }
    expect_heard(&mut stage, &["reconnect"]);
    click_on(&item, 0);
    click_on(&item, 12345);
    expect_heard(&mut stage, &[]);
}

/// The names of the signals, and when they came, until this is dropped.
fn signals_of(item: &str) -> Receiver<(String, Instant)> {
    let (sender, signals) = channel();
    let (ready, started) = channel();
    let rule = format!("type='signal',sender='{item}'");
    std::thread::spawn(move || {
        wait_for(async {
            let connection = Connection::session().await?;
            let mut stream =
                MessageStream::for_match_rule(rule.as_str(), &connection, None).await?;
            let _ = ready.send(());
            while let Some(signal) = poll_fn(|context| pin!(&mut stream).poll_next(context)).await {
                let signal = signal?;
                let name = signal.header().member().map(ToString::to_string);
                if sender
                    .send((name.unwrap_or_default(), Instant::now()))
                    .is_err()
                {
                    break;
                }
            }
            Ok(())
        });
    });
    started.recv_timeout(SOON).expect("a listener");
    signals
}

fn names_of(signals: &Receiver<(String, Instant)>) -> Vec<String> {
    sleep(Duration::from_millis(400));
    signals.try_iter().map(|(name, _)| name).collect()
}

fn changes_are_told() {
    if has_its_own() {
        return;
    }
    let before = picture(2, "before", &rows(""));
    let (_watcher, mut stage, item) = with_tray(&before);
    let signals = signals_of(&item);
    for _ in 0..3 {
        present(&mut stage, &before);
    }
    assert!(names_of(&signals).is_empty());

    let asked = Instant::now();
    push(&mut stage, &picture(2, "after", &rows("")));
    let (name, came) = signals.recv_timeout(SOON).expect("a signal");
    println!("  a change took {:?}", came - asked);
    assert_eq!(name, "NewToolTip");
    assert!(came - asked < Duration::from_millis(100));
    assert!(names_of(&signals).is_empty());

    for nth in 0..100 {
        push(&mut stage, &picture(2, &format!("{nth}"), &rows("")));
    }
    let told = names_of(&signals);
    println!("  a hundred changes were told of {} times", told.len());
    assert_eq!(tip_of(&item), "99");

    let mut ticked = rows("");
    ticked[5]["ticked"] = json!(true);
    ticked[4]["ticked"] = json!(false);
    present(&mut stage, &picture(2, "99", &ticked));
    assert_eq!(names_of(&signals), ["ItemsPropertiesUpdated"]);
    present(&mut stage, &picture(3, "99", &later_rows()));
    assert_eq!(names_of(&signals), ["NewIcon", "LayoutUpdated"]);
}

fn shell_starts_again() {
    if has_its_own() {
        return;
    }
    let (watcher, mut stage, item) = with_tray(&picture(2, "one", &rows("")));
    wait_for_place(&mut stage, "present");
    drop(watcher);
    wait_for_place(&mut stage, "absent");
    for _ in 0..3 {
        let watcher = Watcher::start(true);
        let came = Instant::now();
        assert_eq!(watcher.wait_for_item(), item);
        println!("  registered again after {:?}", came.elapsed());
        wait_for_place(&mut stage, "present");
    }
}

/// How often the threads behind the tray have gone to sleep.
fn sleeps_of(pid: u32) -> u64 {
    let threads = std::fs::read_dir(format!("/proc/{pid}/task")).expect("the threads");
    threads
        .filter_map(Result::ok)
        .filter_map(|thread| {
            let name = std::fs::read_to_string(thread.path().join("comm")).ok()?;
            let status = std::fs::read_to_string(thread.path().join("status")).ok()?;
            let sleeps = status
                .lines()
                .find_map(|line| line.strip_prefix("voluntary_ctxt_switches:"))?;
            (name.trim() == "myntra-native").then(|| sleeps.trim().parse().unwrap_or(0))
        })
        .sum::<u64>()
}

fn nothing_wakes_up() {
    if has_its_own() {
        return;
    }
    let (_watcher, stage, _) = with_tray(&picture(2, "one", &rows("")));
    // A thread that has read a file stays around for 10 seconds.
    sleep(Duration::from_secs(12));
    let before = sleeps_of(stage.pid());
    assert!(before > 0);
    sleep(Duration::from_secs(10));
    let woke = sleeps_of(stage.pid()) - before;
    println!("  woke {woke} times in 10 seconds");
    assert_eq!(woke, 0);
}

fn leaves_nothing() {
    if has_its_own() {
        return;
    }
    let (watcher, mut stage, item) = with_tray(&picture(2, "one", &rows("")));
    assert!(is_owned(&item));
    assert_eq!(stage.ask("tray.dismiss"), Ok(json!(true)));
    assert!(!is_owned(&item));
    let failure = stage.ask(&format!("tray.present {}", picture(2, "two", &rows(""))));
    assert!(
        failure
            .expect_err("it was dismissed")
            .contains("tray.dismissed")
    );
    drop(watcher);
    let again = Watcher::start(true);
    sleep(Duration::from_secs(1));
    assert!(again.items().is_empty());
}

fn no_bus() {
    if has_its_own() {
        return;
    }
    const BUS: &str = "DBUS_SESSION_BUS_ADDRESS";
    let bus = std::env::var(BUS).expect("a bus");
    // SAFETY: nothing else runs in this program between the checks.
    unsafe { std::env::set_var(BUS, "unix:path=/nowhere") };
    let mut stage = Stage::open(&[]);
    // SAFETY: as above.
    unsafe { std::env::set_var(BUS, bus) };
    stage.ask("tray.listen").expect("a listener");
    push(&mut stage, &picture(2, "one", &rows("")));
    let pushed = stage.event("tray.pushed", SOON);
    assert_eq!(pushed["outcome"], "retrying");
    assert_eq!(place(&mut stage), "unknown");
    assert_eq!(stage.ask("tray.dismiss"), Ok(json!(true)));
}

/// Where the desktop draws it, which only GNOME tells. On KDE its color does.
fn icon_on(desktop: Desktop, pid: u32) -> Option<Place> {
    match desktop {
        Desktop::Gnome => {
            let found = evaluate_in_gnome(&format!(
                "(() => {{ const name = Object.keys(Main.panel.statusArea)
                    .find(name => name.includes('StatusNotifierItem-{pid}-'));
                const item = name && Main.panel.statusArea[name];
                return item ? [item.get_transformed_position(),
                    item.get_transformed_size()].flat() : []; }})()"
            ));
            // Without numbers as long as nothing has been drawn.
            let found: Vec<Option<f64>> =
                serde_json::from_str(&found.expect("GNOME answers")).expect("a list");
            let found: Option<Vec<f64>> = found.into_iter().collect();
            let [left, top, width, height] = found?.try_into().ok()?;
            Some(Place {
                x: left + width / 2.0,
                y: top + height / 2.0,
            })
        }
        Desktop::Kde => green_in_the_panel(),
    }
}

/// The third icon is the only thing of this green at the bottom of the screen.
fn green_in_the_panel() -> Option<Place> {
    let screen = std::env::var("DESKTOP_X11").ok();
    let (connection, number) = x11rb::connect(screen.as_deref()).expect("the screen");
    let root = connection.setup().roots[number].root;
    let (width, height) = (1280u16, 60u16);
    let top = 800 - height;
    let image = connection
        .get_image(
            ImageFormat::Z_PIXMAP,
            root,
            0,
            top as i16,
            width,
            height,
            !0,
        )
        .expect("a request")
        .reply()
        .expect("a picture");
    let green: Vec<_> = image
        .data
        .as_chunks::<4>()
        .0
        .iter()
        .enumerate()
        .filter(|(_, [blue, green, red, _])| {
            *red < 70 && *green > 110 && *blue > 90 && *blue < *green + 20
        })
        .map(|(at, _)| (at % usize::from(width), at / usize::from(width)))
        .collect();
    let middle = |of: fn(&(usize, usize)) -> usize| {
        let mut all: Vec<_> = green.iter().map(of).collect();
        all.sort_unstable();
        all[all.len() / 2] as f64
    };
    (green.len() > 20).then(|| Place {
        x: middle(|at| at.0),
        y: middle(|at| at.1) + f64::from(top),
    })
}

fn open_in(desktop: Desktop) -> (Stage, Place) {
    let stage = open_with(&picture(3, "Myntra - one", &rows("Ctrl+Alt+V")));
    eventually("the icon on the desktop", || {
        icon_on(desktop, stage.pid()).is_some()
    });
    sleep(Duration::from_secs(1));
    let at = icon_on(desktop, stage.pid()).expect("the icon");
    println!("  {desktop:?} has it at {}, {}", at.x, at.y);
    (stage, at)
}

fn desktop_shows_it() {
    let Some(desktop) = Desktop::of_wayland() else {
        return;
    };
    let (mut stage, at) = open_in(desktop);
    assert_eq!(place(&mut stage), "present");
    match desktop {
        Desktop::Gnome => {
            hand::click(at, Button::Right, 1);
            let rows = evaluate_in_gnome(&format!(
                "(() => {{ const name = Object.keys(Main.panel.statusArea)
                    .find(name => name.includes('StatusNotifierItem-{}-'));
                const menu = Main.panel.statusArea[name].menu;
                return [menu.isOpen, menu._getMenuItems().map(row => [
                    row.label ? row.label.text : '', row.sensitive,
                    row.get_transformed_position(), row.get_transformed_size()].flat())];
                }})()",
                stage.pid()
            ));
            let found: Value = serde_json::from_str(&rows.expect("GNOME answers")).expect("rows");
            println!("  {found}");
            assert_eq!(found[0], true);
            let rows = found[1].as_array().expect("rows");
            assert_eq!(rows[0][0], "Show a_b & c (Ctrl+Alt+V)");
            assert_eq!(rows[1][1], false);
            let exit = rows.last().expect("a row");
            let number = |nth: usize| exit[nth].as_f64().expect("a number");
            let middle = Place {
                x: number(2) + number(4) / 2.0,
                y: number(3) + number(5) / 2.0,
            };
            hand::click(middle, Button::Left, 1);
            expect_heard(&mut stage, &["exit"]);
        }
        Desktop::Kde => {
            hand::click(at, Button::Left, 1);
            expect_heard(&mut stage, &["a click"]);
            hand::click(at, Button::Right, 1);
            sleep(Duration::from_secs(1));
            keys(&["Down", "Return"]);
            expect_heard(&mut stage, &["show"]);
        }
    }
}

fn keys(names: &[&str]) {
    let screen = std::env::var("DESKTOP_X11").expect("the screen of KDE");
    for name in names {
        let status = std::process::Command::new("xdotool")
            .env("DISPLAY", &screen)
            .args(["key", name])
            .status();
        assert!(status.expect("xdotool").success());
        sleep(Duration::from_millis(200));
    }
}

fn desktop_tray_goes_and_comes() {
    let Some(desktop) = Desktop::of_wayland() else {
        return;
    };
    let (mut stage, _) = open_in(desktop);
    let extension = || {
        let extensions = std::fs::read_dir("/usr/share/gnome-shell/extensions");
        extensions
            .expect("the extensions")
            .filter_map(Result::ok)
            .map(|extension| extension.file_name().to_string_lossy().into_owned())
            .find(|name| name.contains("ppindicator"))
            .expect("the one for the tray")
    };
    let run = |program: &str, arguments: &[&str]| {
        let status = std::process::Command::new(program).args(arguments).status();
        assert!(status.expect("the program").success(), "{program}");
    };
    match desktop {
        Desktop::Gnome => run("gnome-extensions", &["disable", &extension()]),
        Desktop::Kde => run("pkill", &["-KILL", "-x", "plasmashell"]),
    }
    if desktop == Desktop::Gnome {
        wait_for_place(&mut stage, "absent");
    } else {
        sleep(Duration::from_secs(2));
        let watcher = all_of(WATCHER, WATCHER_PATH, WATCHER);
        let has_host = bool::try_from(&watcher["IsStatusNotifierHostRegistered"]);
        println!("  KDE says {has_host:?} without its panel");
        let expected = if has_host == Ok(true) {
            "present"
        } else {
            "absent"
        };
        wait_for_place(&mut stage, expected);
        assert!(icon_on(desktop, stage.pid()).is_none());
    }
    let plasma = match desktop {
        Desktop::Gnome => {
            run("gnome-extensions", &["enable", &extension()]);
            None
        }
        Desktop::Kde => Some(std::process::Command::new("plasmashell").spawn()),
    };
    let end = Instant::now() + Duration::from_secs(30);
    while place(&mut stage) != "present" {
        assert!(Instant::now() < end, "the tray never came back");
        sleep(Duration::from_millis(100));
    }
    eventually("the icon again", || icon_on(desktop, stage.pid()).is_some());
    drop(stage);
    sleep(Duration::from_secs(1));
    if let Some(Ok(mut plasma)) = plasma {
        let _ = plasma.try_wait();
    }
}
