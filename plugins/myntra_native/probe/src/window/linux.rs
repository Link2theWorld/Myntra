use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::thread::{JoinHandle, sleep};
use std::time::Duration;

use serde_json::json;
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
use tokio::sync::oneshot::{Receiver, Sender, channel};
use x11rb::connection::Connection as _;
use x11rb::protocol::randr::{ConnectionExt as _, ModeFlag, ModeInfo, Rotation, SetConfig};
use x11rb::protocol::xproto::{
    AtomEnum, ClientMessageEvent, ConfigureWindowAux, ConnectionExt as _, CreateWindowAux,
    EventMask, ImageFormat, Window, WindowClass,
};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;
use zbus::OwnedObjectPath;

use super::{SPOT, bounds, is_near, placement, seen, shown, snapshot, until};
use crate::hand::{self, Button, Place};
use crate::look::{Desktop, Seen, evaluate_in_gnome, windows_of};
use crate::stage::eventually;

/// On Wayland the handle is in the shadow, and on X11 without one the window has a
/// narrow border for it.
pub fn grip() -> f64 {
    if Desktop::of_wayland().is_some() {
        3.0
    } else {
        -1.0
    }
}

pub const DOUBLE_CLICK_MAXIMIZES: bool = true;
/// Asking a desktop on Wayland what is there takes most of this.
pub const SHOWING: Duration = Duration::from_millis(400);

fn x11() -> Option<X11> {
    if Desktop::of_wayland().is_some() {
        return None;
    }
    let (connection, screen) = x11rb::connect(None).expect("the X11 screen");
    let root = connection.setup().roots[screen].root;
    Some(X11 { connection, root })
}

struct X11 {
    connection: RustConnection,
    root: Window,
}

impl X11 {
    fn atom(&self, name: &str) -> u32 {
        let asked = self.connection.intern_atom(false, name.as_bytes());
        asked.expect("asked").reply().expect("an atom").atom
    }

    fn numbers(&self, window: Window, name: &str, count: u32) -> Vec<u32> {
        let name = self.atom(name);
        let found = self
            .connection
            .get_property(false, window, name, AtomEnum::ANY, 0, count)
            .expect("asked")
            .reply()
            .expect("a property");
        found.value32().map(Iterator::collect).unwrap_or_default()
    }

    fn text(&self, window: Window, name: &str) -> String {
        let name = self.atom(name);
        let found = self
            .connection
            .get_property(false, window, name, AtomEnum::ANY, 0, 200)
            .expect("asked")
            .reply()
            .expect("a property");
        String::from_utf8_lossy(&found.value).into_owned()
    }

    /// Also while it is hidden.
    fn window_of(&self, pid: u32) -> Window {
        let tree = self.connection.query_tree(self.root).expect("asked");
        let mut waiting = tree.reply().expect("the windows").children;
        while let Some(window) = waiting.pop() {
            let is_ours = self.numbers(window, "_NET_WM_PID", 1) == [pid];
            if is_ours && !self.text(window, "WM_CLASS").is_empty() {
                let size = self.connection.get_geometry(window).expect("asked");
                if size.reply().is_ok_and(|size| size.width > 100) {
                    return window;
                }
            }
            if let Ok(Ok(tree)) = self.connection.query_tree(window).map(|tree| tree.reply()) {
                waiting.extend(tree.children);
            }
        }
        panic!("no window of {pid}");
    }

    /// As a taskbar asks it.
    fn tell_desktop(&self, window: Window, what: &str, data: [u32; 5]) {
        let message = ClientMessageEvent::new(32, window, self.atom(what), data);
        let to = EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY;
        self.connection
            .send_event(false, self.root, to, message)
            .expect("sent");
        self.connection.sync().expect("done");
    }
}

pub fn is_in_front(pid: u32) -> Option<bool> {
    if let Some(x11) = x11() {
        let active = x11.numbers(x11.root, "_NET_ACTIVE_WINDOW", 1);
        let active = *active.first()?;
        return Some(active != 0 && x11.numbers(active, "_NET_WM_PID", 1) == [pid]);
    }
    if Desktop::of_wayland() != Some(Desktop::Gnome) {
        return None;
    }
    let found = evaluate_in_gnome("global.display.focus_window?.get_pid() ?? 0");
    Some(found.expect("the window in front") == pid.to_string())
}

pub fn is_on_top(pid: u32) -> Option<bool> {
    let x11 = x11()?;
    sleep(Duration::from_millis(300));
    let above = x11.atom("_NET_WM_STATE_ABOVE");
    let state = x11.numbers(x11.window_of(pid), "_NET_WM_STATE", 20);
    Some(state.contains(&above))
}

/// Nobody needs a leave for that here.
pub fn hand_over(_pid: u32) {}

pub struct Cover {
    _x11: X11,
}

/// Over it and with the keyboard. On Wayland the desktop gives that to nobody who asks.
pub fn cover([left, top, width, height]: [f64; 4]) -> Option<Cover> {
    let X11 { connection, root } = x11()?;
    let window = connection.generate_id().expect("a name for a window");
    connection
        .create_window(
            0,
            window,
            root,
            left as i16,
            top as i16,
            width as u16,
            height as u16,
            0,
            WindowClass::INPUT_OUTPUT,
            0,
            &CreateWindowAux::new().background_pixel(0x0080_8080),
        )
        .expect("asked")
        .check()
        .expect("a window over it");
    connection.map_window(window).expect("asked");
    connection.sync().expect("done");
    sleep(Duration::from_secs(1));
    let x11 = X11 { connection, root };
    x11.tell_desktop(window, "_NET_ACTIVE_WINDOW", [2, 0, 0, 0, 0]);
    eventually("the cover in front", || {
        x11.numbers(root, "_NET_ACTIVE_WINDOW", 1) == [window]
    });
    sleep(Duration::from_millis(500));
    Some(Cover { _x11: x11 })
}

/// A screen saver, as desktops have one that do not tell the login service. It ends
/// with the program that kept it, as when a desktop crashes.
pub struct Lock {
    stop: Option<Sender<()>>,
    running: Option<JoinHandle<()>>,
}

struct Saver;

#[zbus::interface(name = "org.gnome.ScreenSaver")]
impl Saver {
    fn get_active(&self) -> bool {
        true
    }
}

const SAVER: &str = "org.gnome.ScreenSaver";
const SAVER_PATH: &str = "/org/gnome/ScreenSaver";

async fn save_the_screen(stopped: Receiver<()>) -> zbus::Result<()> {
    let connection = zbus::connection::Builder::session()
        .name(SAVER)
        .serve_at(SAVER_PATH, Saver)
        .build()
        .await?;
    let nobody = None::<&str>;
    connection
        .emit_signal(nobody, SAVER_PATH, SAVER, "ActiveChanged", &(true,))
        .await?;
    let _ = stopped.await;
    Ok(())
}

pub fn lock(_pid: u32) -> Option<Lock> {
    if Desktop::of_wayland().is_some() {
        return None;
    }
    let (stop, stopped) = channel();
    let running = std::thread::spawn(move || {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("a runtime")
            .block_on(save_the_screen(stopped))
            .expect("a screen saver");
    });
    Some(Lock {
        stop: Some(stop),
        running: Some(running),
    })
}

impl Drop for Lock {
    fn drop(&mut self) {
        self.stop.take();
        if let Some(running) = self.running.take() {
            let _ = running.join();
        }
    }
}

pub fn color_at(at: Place) -> Option<[u8; 3]> {
    if Desktop::of_wayland() == Some(Desktop::Gnome) {
        return in_gnome(at);
    }
    let screen = Desktop::of_wayland().map(|_| std::env::var("DESKTOP_X11").expect("its screen"));
    let (connection, number) = x11rb::connect(screen.as_deref()).expect("the X11 screen");
    let root = connection.setup().roots[number].root;
    let (x, y) = (at.x as i16, at.y as i16);
    let picture = connection
        .get_image(ImageFormat::Z_PIXMAP, root, x, y, 1, 1, !0)
        .expect("asked")
        .reply()
        .expect("a picture");
    let [blue, green, red, ..] = picture.data[..] else {
        panic!("{picture:?}");
    };
    Some([red, green, blue])
}

fn in_gnome(at: Place) -> Option<[u8; 3]> {
    let file = std::env::temp_dir().join("myntra-probe.png");
    let _ = std::fs::remove_file(&file);
    let output = Command::new("gdbus")
        .args(["call", "--session", "-d", "org.gnome.Shell.Screenshot"])
        .args(["-o", "/org/gnome/Shell/Screenshot"])
        .args(["-m", "org.gnome.Shell.Screenshot.ScreenshotArea"])
        .args([at.x.round().to_string(), at.y.round().to_string()])
        .args(["2", "2", "false"])
        .arg(&file)
        .output()
        .expect("gdbus");
    if !file.exists() {
        println!("  {}", String::from_utf8_lossy(&output.stderr).trim());
        return None;
    }
    let output = Command::new("convert")
        .arg(&file)
        .args(["-crop", "1x1+0+0", "-depth", "8", "rgb:-"])
        .output()
        .expect("convert");
    output.stdout.get(..3)?.try_into().ok()
}

/// As the desktop asks for it: with `WM_DELETE_WINDOW`, or what Wayland has for that.
pub fn close(_window: &Seen, pid: u32) {
    if let Some(x11) = x11() {
        x11.tell_desktop(x11.window_of(pid), "_NET_CLOSE_WINDOW", [0, 2, 0, 0, 0]);
    } else if Desktop::of_wayland() == Some(Desktop::Gnome) {
        let question = format!(
            "global.get_window_actors().map(actor => actor.meta_window)
                .filter(window => window.get_pid() === {pid})
                .forEach(window => window.delete(global.get_current_time()))"
        );
        evaluate_in_gnome(&question).expect("closed");
    } else {
        // Alt+F4 with the keyboard of the screen that KDE is on.
        let screen = std::env::var("DESKTOP_X11").expect("its screen");
        let pressed = Command::new("xdotool")
            .env("DISPLAY", screen)
            .args(["key", "alt+F4"])
            .status();
        assert!(pressed.expect("xdotool").success());
    }
}

/// The part of the login service that says whether the session is locked, on a bus of
/// its own in place of the one of the computer.
struct Login;

#[zbus::interface(name = "org.freedesktop.login1.Manager")]
impl Login {
    fn get_user(&self, _user: u32) -> OwnedObjectPath {
        path_of(USER)
    }
}

struct User;

#[zbus::interface(name = "org.freedesktop.login1.User")]
impl User {
    #[zbus(property)]
    fn display(&self) -> (String, OwnedObjectPath) {
        ("2".to_owned(), path_of(SESSION))
    }
}

struct Session {
    is_locked: bool,
}

#[zbus::interface(name = "org.freedesktop.login1.Session")]
impl Session {
    #[zbus(property)]
    fn locked_hint(&self) -> bool {
        self.is_locked
    }
}

const USER: &str = "/org/freedesktop/login1/user/self";
const SESSION: &str = "/org/freedesktop/login1/session/_32";

fn path_of(path: &'static str) -> OwnedObjectPath {
    path.try_into().expect("a path")
}

async fn play_login(address: String, mut locks: UnboundedReceiver<bool>) -> zbus::Result<()> {
    let connection = zbus::connection::Builder::address(address.as_str())
        .name("org.freedesktop.login1")
        .serve_at("/org/freedesktop/login1", Login)
        .serve_at(USER, User)
        .serve_at(SESSION, Session { is_locked: false })
        .build()
        .await?;
    while let Some(is_locked) = locks.recv().await {
        let server = connection.object_server();
        let session = server.interface::<_, Session>(SESSION).await?;
        session.get_mut().await.is_locked = is_locked;
        let now = session.get().await;
        now.locked_hint_changed(session.signal_emitter()).await?;
    }
    Ok(())
}

/// For GNOME and the other desktops that leave it to the login service.
pub fn locked_by_login() {
    let mut bus = Command::new("dbus-daemon")
        .args(["--session", "--nofork", "--print-address=1"])
        .stdout(Stdio::piped())
        .spawn()
        .expect("a bus");
    let mut address = String::new();
    let output = bus.stdout.take().expect("its address");
    BufReader::new(output)
        .read_line(&mut address)
        .expect("its address");
    let address = address.trim().to_owned();
    let (lock, locks) = unbounded_channel();
    let played = address.clone();
    let playing = std::thread::spawn(move || {
        tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("a runtime")
            .block_on(play_login(played, locks))
            .expect("the login service");
    });
    sleep(Duration::from_millis(500));

    // SAFETY: nothing else here reads or changes the environment at the same time.
    unsafe { std::env::set_var("DBUS_SYSTEM_BUS_ADDRESS", &address) };
    let mut stage = shown(&placement(SPOT));
    // SAFETY: as above.
    unsafe { std::env::remove_var("DBUS_SYSTEM_BUS_ADDRESS") };
    for is_locked in [true, false] {
        lock.send(is_locked).expect("the login service is there");
        until(&mut stage, "as the session", |now| {
            now["screenDark"] == is_locked
        });
    }
    // A service that goes away while the screen is locked leaves nobody in the dark.
    lock.send(true).expect("the login service is there");
    until(&mut stage, "dark", |now| now["screenDark"] == true);
    let _ = bus.kill();
    let _ = bus.wait();
    until(&mut stage, "light", |now| now["screenDark"] == false);
    drop(lock);
    let _ = playing.join();
}

/// The menu comes from the desktop. The window manager on X11 here has none to offer,
/// and KDE does not tell what it has open.
pub fn window_menu() {
    if Desktop::of_wayland() != Some(Desktop::Gnome) {
        println!("  this desktop cannot be asked for it");
        return;
    }
    let menu = "Main.wm._windowMenuManager._manager.activeMenu";
    let is_open = || evaluate_in_gnome(&format!("!!{menu}")).expect("the menu") == "true";
    let mut stage = shown(&placement(SPOT));
    assert!(!is_open());
    let bar = super::middle_of_the_bar(&seen(&stage));
    hand::click(bar, Button::Right, 1);
    eventually("the menu", is_open);
    evaluate_in_gnome(&format!("{menu}.close()")).expect("closed");
    eventually("no menu", || !is_open());
    assert_eq!(snapshot(&mut stage)["visible"], true);
}

pub fn minimizes_instead() {
    let mut stage = shown(&placement(SPOT));
    stage
        .ask(r#"window.leaving {"leaving":false}"#)
        .expect("staying");
    stage.ask("window.hide").expect("hide");
    eventually("nothing", || !super::is_seen(&stage));
    until(&mut stage, "minimized", |now| {
        now["minimized"] == true && now["visible"] == true
    });
    stage.ask("window.toggle").expect("toggle");
    eventually("the window", || super::is_seen(&stage));
    until(&mut stage, "back", |now| now["minimized"] == false);
}

pub fn hidden_change() {
    let Some(x11) = x11() else {
        println!("  nobody else can move a window on Wayland");
        return;
    };
    let mut stage = shown(&placement(SPOT));
    let before = seen(&stage);
    stage.ask("window.hide").expect("hide");
    stage.ask("window.listen").expect("listen");
    sleep(Duration::from_secs(1));
    let window = x11.window_of(stage.pid());
    let other = ConfigureWindowAux::new().x(5).y(5).width(900).height(450);
    x11.connection
        .configure_window(window, &other)
        .expect("asked")
        .check()
        .expect("another size");
    sleep(Duration::from_secs(1));
    stage.ask("window.show").expect("show");
    sleep(Duration::from_millis(1500));
    let after = seen(&stage);
    println!("  {before:?} to {after:?}");
    assert!(is_near(&super::place_of(&before), &super::place_of(&after)));
    let saved = stage.ask("window.placement").expect("the place");
    assert!((saved["width"].as_f64().unwrap() - SPOT[2]).abs() <= 1.0);
}

/// The screen shrinks while the window is hidden on a part that is gone afterwards.
pub fn lost_display() {
    let Some(x11) = x11() else {
        println!("  only X11 can have a display taken away here");
        return;
    };
    let screen = Screen::of(&x11);
    let mut stage = shown(&placement([840.0, 300.0, 420.0, 450.0]));
    assert!(bounds(&snapshot(&mut stage))[0] >= 839.0);
    stage.ask("window.hide").expect("hide");
    screen.shrink();
    let displays = stage.ask("window.displays").expect("the displays");
    stage.ask("window.show").expect("show");
    sleep(Duration::from_millis(1500));
    let now = bounds(&snapshot(&mut stage));
    screen.grow();
    println!("  {displays}, and it came back at {now:?}");
    assert_eq!(displays[0]["area"], json!([0.0, 0.0, 800.0, 600.0]));
    assert!(
        now[0] + now[2] <= 801.0 && now[1] + 32.0 <= 601.0,
        "{now:?}"
    );
}

/// The one screen of an X11 server without a cable.
struct Screen<'a> {
    x11: &'a X11,
    crtc: u32,
    output: u32,
    large: u32,
    small: u32,
}

impl<'a> Screen<'a> {
    fn of(x11: &'a X11) -> Self {
        let asked = x11
            .connection
            .randr_get_screen_resources_current(x11.root)
            .expect("asked");
        let now = asked.reply().expect("the screen");
        let (crtc, output) = (now.crtcs[0], now.outputs[0]);
        let mode = ModeInfo {
            id: 0,
            width: 800,
            height: 600,
            dot_clock: 40_000_000,
            hsync_start: 840,
            hsync_end: 968,
            htotal: 1056,
            hskew: 0,
            vsync_start: 601,
            vsync_end: 605,
            vtotal: 628,
            name_len: 5,
            mode_flags: ModeFlag::default(),
        };
        let made = x11
            .connection
            .randr_create_mode(x11.root, mode, b"small")
            .expect("asked");
        let small = made.reply().expect("a smaller size").mode;
        x11.connection
            .randr_add_output_mode(output, small)
            .expect("asked")
            .check()
            .expect("the smaller size");
        Self {
            x11,
            crtc,
            output,
            large: now.modes[0].id,
            small,
        }
    }

    fn take(&self, mode: u32) {
        let asked = self
            .x11
            .connection
            .randr_get_screen_resources_current(self.x11.root)
            .expect("asked");
        let time = asked.reply().expect("the screen").config_timestamp;
        let set = self
            .x11
            .connection
            .randr_set_crtc_config(
                self.crtc,
                x11rb::CURRENT_TIME,
                time,
                0,
                0,
                mode,
                Rotation::ROTATE0,
                &[self.output],
            )
            .expect("asked");
        assert_eq!(
            set.reply().expect("another size").status,
            SetConfig::SUCCESS
        );
    }

    fn resize(&self, width: u16, height: u16) {
        self.x11
            .connection
            .randr_set_screen_size(self.x11.root, width, height, 300, 200)
            .expect("asked")
            .check()
            .expect("another size");
    }

    fn shrink(&self) {
        self.take(self.small);
        self.resize(800, 600);
        sleep(Duration::from_secs(1));
    }

    fn grow(&self) {
        self.resize(1280, 800);
        self.take(self.large);
        sleep(Duration::from_secs(1));
    }
}

pub fn runner() {
    let stage = shown(&json!({}));
    let id = "io.github.link2theworld.myntra.stage";
    if let Some(x11) = x11() {
        let window = x11.window_of(stage.pid());
        let class = x11.text(window, "WM_CLASS");
        println!("  {class:?}");
        assert!(class.starts_with(id));
        let icon = x11.numbers(window, "_NET_WM_ICON", 2);
        assert_eq!(icon, [256, 256]);
    } else if Desktop::of_wayland() == Some(Desktop::Gnome) {
        let question = format!(
            "global.get_window_actors().map(actor => actor.meta_window)
                .filter(window => window.get_pid() === {})
                .map(window => window.get_gtk_application_id() ?? window.get_wm_class())",
            stage.pid()
        );
        let found = evaluate_in_gnome(&question).expect("its name");
        assert!(found.contains(id), "{found}");
    }
    // A second one hands over and leaves.
    let second = crate::stage::command(&["hello"])
        .output()
        .expect("a second one");
    assert!(second.status.success(), "{second:?}");
    eventually("the first one still there", || {
        !windows_of(stage.pid()).is_empty()
    });
    let mut stage = stage;
    until(&mut stage, "there", |now| now["visible"] == true);
}
