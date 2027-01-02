#[path = "portal.rs"]
mod portal;

use std::process::{Child, Command};
use std::sync::{Mutex, PoisonError};
use std::thread::sleep;
use std::time::Duration;

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{
    AutoRepeatMode, ChangeKeyboardControlAux, ConnectionExt as _, GrabMode, KEY_PRESS_EVENT,
    KEY_RELEASE_EVENT, ModMask,
};
use x11rb::protocol::xtest::ConnectionExt as _;
use x11rb::rust_connection::RustConnection;

use super::*;
use crate::look::{Desktop, evaluate_in_gnome};
use crate::{Check, hand};

pub const CHECKS: &[Check] = &[
    ("a press is heard in time", || {
        on_x11(|| pressed_in_time(V, S))
    }),
    ("a key that is held counts once", || {
        on_x11(|| held_counts_once(V));
    }),
    ("the window comes and goes with it", || {
        on_x11(|| turns_the_window(V));
    }),
    ("nothing less and nothing more", || {
        on_x11(|| nothing_less_and_nothing_more(V, S));
    }),
    ("the locks make no difference", || on_x11(locks)),
    ("with the Windows key", || on_x11(with_super)),
    ("the others stay while one changes", || {
        on_x11(|| others_stay(V, S, P));
    }),
    ("the place counts on any layout", || on_x11(layouts)),
    ("the second of two layouts", || on_x11(second_layout)),
    ("who else has it", || on_x11(others)),
    ("every key there is", || on_x11(every_key)),
    ("with nothing to do nothing wakes up", || {
        on_x11(|| sleeps_soundly(V, sleeps_of));
    }),
    ("the portal says yes", || on_x11(portal::says_yes)),
    ("the portal says no", || on_x11(portal::says_no)),
    ("the user takes their time", || on_x11(portal::takes_time)),
    ("the portal goes away", || on_x11(portal::goes_away)),
    ("there is no portal", || on_x11(portal::is_missing)),
    ("nothing wakes up on Wayland", || on_x11(portal::is_quiet)),
    ("the desktop itself", on_wayland),
];

/// By the keycodes of X11.
const V: Place = place(0x0007_0019, 55);
const S: Place = place(0x0007_0016, 39);
const P: Place = place(0x0007_0013, 33);
const Q: Place = place(0x0007_0014, 24);
const Y: Place = place(0x0007_001c, 29);
const SEMICOLON: Place = place(0x0007_0033, 47);
const CAPS_LOCK: Place = place(0x0007_0039, 66);
const NUM_LOCK: Place = place(0x0007_0053, 77);

const fn place(usb: u32, code: u16) -> Place {
    Place { usb, code }
}

fn on_x11(check: impl FnOnce()) {
    if std::env::var_os("WAYLAND_DISPLAY").is_some() {
        println!("  this one is for X11");
    } else {
        check();
    }
}

static KEYBOARD: Mutex<Option<(RustConnection, u32)>> = Mutex::new(None);

fn with_screen<T>(work: impl FnOnce(&RustConnection, u32) -> T) -> T {
    let mut keyboard = KEYBOARD.lock().unwrap_or_else(PoisonError::into_inner);
    let (connection, root) = keyboard.get_or_insert_with(|| {
        let kde = Desktop::of_wayland() == Some(Desktop::Kde);
        let screen = kde.then(|| std::env::var("DESKTOP_X11").expect("the screen KDE is on"));
        let (connection, number) = x11rb::connect(screen.as_deref()).expect("the X11 screen");
        let root = connection.setup().roots[number].root;
        if kde {
            // It would be KDE's turn to repeat, as it is with a keyboard that is real.
            let once = ChangeKeyboardControlAux::new().auto_repeat_mode(AutoRepeatMode::OFF);
            let asked = connection.change_keyboard_control(&once);
            asked.expect("a screen").check().expect("a keyboard");
        }
        (connection, root)
    });
    work(connection, *root)
}

fn send(keycode: u16, is_down: bool) {
    if Desktop::of_wayland() == Some(Desktop::Gnome) {
        return in_gnome(keycode - 8, is_down);
    }
    with_screen(|connection, root| {
        let what = if is_down {
            KEY_PRESS_EVENT
        } else {
            KEY_RELEASE_EVENT
        };
        connection
            .xtest_fake_input(what, keycode as u8, 0, root, 0, 0, 0)
            .expect("a screen")
            .check()
            .expect("the key moves");
    });
}

/// GNOME lets nobody else press a key, so the keyboard is one of its own.
fn in_gnome(key: u16, is_down: bool) {
    let state = if is_down { "PRESSED" } else { "RELEASED" };
    evaluate_in_gnome(&format!(
        "{{
            const {{Clutter, GLib}} = imports.gi;
            const seat = () => (global.stage.get_context
                ? global.stage.get_context().get_backend()
                : Clutter.get_default_backend()).get_default_seat();
            globalThis.probeKeys ??= seat().create_virtual_device(
                Clutter.InputDeviceType.KEYBOARD_DEVICE);
            globalThis.probeKeys.notify_key(GLib.get_monotonic_time(), {key},
                Clutter.KeyState.{state});
            true;
        }}"
    ))
    .expect("a keyboard in GNOME");
}

pub fn modifier(modifier: Modifier, is_down: bool) {
    send(
        match modifier {
            Control => 37,
            Alt => 64,
            Shift => 50,
            Modifier::Meta => 133,
        },
        is_down,
    );
}

/// The screen repeats it by itself.
pub fn key(key: Place, _: &[Modifier], time: Duration) {
    send(key.code, true);
    sleep(time);
    send(key.code, false);
}

fn use_layouts(names: &[&str]) {
    let status = Command::new("setxkbmap").args(names).status();
    assert!(status.expect("setxkbmap").success());
    sleep(Duration::from_millis(500));
}

fn locks() {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", V, USUAL)]);
    for lock in [CAPS_LOCK, NUM_LOCK] {
        press(lock, &[]);
        press(V, USUAL);
        assert_eq!(heard(&mut stage), ["view"]);
    }
    press(CAPS_LOCK, &[]);
    press(V, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
    press(NUM_LOCK, &[]);
}

fn with_super() {
    let modifiers = &[Modifier::Meta, Shift];
    let mut stage = listening();
    let results = apply(&mut stage, &[hotkey("view", V, modifiers)]);
    assert_eq!(problems(&results), [None]);
    press(V, modifiers);
    assert_eq!(heard(&mut stage), ["view"]);
}

/// What is printed on them is from the layouts of xkeyboard-config.
fn layouts() {
    let mut stage = listening();
    let wanted = [
        hotkey("q", Q, USUAL),
        hotkey("y", Y, USUAL),
        hotkey("semicolon", SEMICOLON, USUAL),
    ];
    apply(&mut stage, &wanted);
    for (name, labels) in [
        ("fr", ["A", "Y", "M"]),
        ("de", ["Q", "Z", "Ö"]),
        ("us", ["Q", "Y", ";"]),
    ] {
        use_layouts(&[name]);
        assert_eq!(
            [Q, Y, SEMICOLON].map(|place| label(&mut stage, place)),
            labels
        );
        for (place, id) in [(Q, "q"), (Y, "y"), (SEMICOLON, "semicolon")] {
            press(place, USUAL);
            assert_eq!(heard(&mut stage), [id], "on {name}");
        }
    }
}

fn second_layout() {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", S, USUAL)]);
    use_layouts(&["us,ru", "-option", "grp:caps_toggle"]);
    assert_eq!(label(&mut stage, S), "S");
    press(CAPS_LOCK, &[]);
    assert_eq!(label(&mut stage, S), "Ы");
    press(S, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
    use_layouts(&["us", "-option", ""]);
}

fn others() {
    let mut stage = listening();
    let wanted = hotkey("view", V, USUAL);
    let modifiers = ModMask::CONTROL | ModMask::M1;
    let take = || {
        with_screen(|connection, root| {
            let asked = connection.grab_key(
                false,
                root,
                modifiers,
                V.code as u8,
                GrabMode::ASYNC,
                GrabMode::ASYNC,
            );
            asked.expect("a screen").check().is_ok()
        })
    };
    let let_go = || {
        with_screen(|connection, root| {
            let asked = connection.ungrab_key(V.code as u8, root, modifiers);
            asked.expect("a screen").check().expect("it is given back");
        });
    };
    assert!(take());
    assert_eq!(check(&mut stage, &wanted), "takenByApp");
    let both = [wanted.clone(), hotkey("start", S, USUAL)];
    let results = apply(&mut stage, &both);
    assert_eq!(problems(&results), [Some("takenByApp"), None]);
    press(S, USUAL);
    assert_eq!(heard(&mut stage), ["start"]);
    let_go();
    assert_eq!(check(&mut stage, &wanted), Value::Null);
    assert_eq!(problems(&apply(&mut stage, &both)), [None, None]);
    press(V, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
    assert!(!take());
    apply(&mut stage, &[]);
    assert!(take());
    let_go();
}

fn every_key() {
    // Openbox has the first ones, and the server switches the screen with the rest.
    let mut taken = vec!["tab", "arrowUp", "arrowLeft", "arrowRight", "arrowDown"];
    taken.extend(["numpadAdd", "numpadSubtract"]);
    taken.extend([
        "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
    ]);
    every_key::try_all("kLinuxToPhysicalKey", 101, &taken);
}

/// How often our threads have gone to sleep, by their names.
fn sleeps_of(pid: u32) -> Vec<(String, u64)> {
    let threads = std::fs::read_dir(format!("/proc/{pid}/task")).expect("the threads");
    let mut found: Vec<_> = threads
        .filter_map(Result::ok)
        .filter_map(|thread| {
            let name = std::fs::read_to_string(thread.path().join("comm")).ok()?;
            let status = std::fs::read_to_string(thread.path().join("status")).ok()?;
            let sleeps = status
                .lines()
                .find_map(|line| line.strip_prefix("voluntary_ctxt_switches:"))?;
            let name = name.trim().to_owned();
            let sleeps = sleeps.trim().parse().ok()?;
            name.starts_with("myntra-").then_some((name, sleeps))
        })
        .collect();
    found.sort();
    found
}

/// GNOME and KDE each have a window of their own for the question.
fn on_wayland() {
    let Some(desktop) = Desktop::of_wayland() else {
        println!("  this one is for a desktop on Wayland");
        return;
    };
    let _portal = introduce();
    let is_bound = |results: &[Value]| results.iter().all(|result| result["problem"].is_null());
    let mut stage = listening();
    let other = [hotkey("other", P, USUAL)];
    let results = apply(&mut stage, &other);
    // The KDE of Debian 13 does not ask.
    if !is_bound(&results) {
        assert_eq!(problems(&results), [Some("needsConsent")]);
        assert_eq!(results[0]["osCode"], Value::Null, "nobody has answered yet");
        decide(desktop, false, || {
            apply(&mut stage, &other)[0]["osCode"] == 1
        });
        sleep(Duration::from_secs(2));
        let results = apply(&mut stage, &other);
        assert_eq!(results[0]["osCode"], 1, "it asks again by itself");
    }
    let wanted = [hotkey("view", V, USUAL), hotkey("start", S, USUAL)];
    decide(desktop, true, || is_bound(&apply(&mut stage, &wanted)));
    let results = apply(&mut stage, &wanted);
    assert_eq!(results[0]["shownAs"], "Ctrl+Alt+V");
    assert_eq!(results[1]["shownAs"], "Ctrl+Alt+S");

    let times = [(V, "view"), (S, "start"), (V, "view")]
        .map(|(place, id)| time_of_press(&mut stage, place, USUAL, id));
    println!("  from the key to the interface: {times:?}");
    assert!(times.iter().min() < Some(&Duration::from_millis(50)));
    heard(&mut stage);
    hold(V, USUAL, Duration::from_millis(1500));
    assert_eq!(heard(&mut stage), ["view"]);

    drop(stage);
    let mut stage = listening();
    assert!(is_bound(&apply(&mut stage, &wanted)), "it asks each time");
    press(S, USUAL);
    assert_eq!(heard(&mut stage), ["start"]);
    sleep(Duration::from_secs(12));
    let before = sleeps_of(stage.pid());
    sleep(Duration::from_secs(10));
    assert_eq!(sleeps_of(stage.pid()), before);
}

/// Until it has got through.
fn decide(desktop: Desktop, is_yes: bool, mut has_it: impl FnMut() -> bool) {
    for _ in 0..15 {
        if has_it() {
            return;
        }
        sleep(Duration::from_secs(1));
        answer(desktop, is_yes);
    }
    panic!("the desktop does not hear the answer");
}

fn answer(desktop: Desktop, is_yes: bool) {
    const ENTER: Place = place(0x0007_0028, 36);
    const ESCAPE: Place = place(0x0007_0029, 9);
    if desktop == Desktop::Kde {
        return press(if is_yes { ENTER } else { ESCAPE }, &[]);
    }
    let across = if is_yes { "at.width - 40" } else { "50" };
    let button = evaluate_in_gnome(&format!(
        "const window = global.get_window_actors().map(actor => actor.meta_window)
            .find(window => window.get_wm_class()?.endsWith('GlobalShortcutsProvider'));
        const at = window?.get_frame_rect();
        at ? [at.x + {across}, at.y + 23] : []",
    ));
    let button: Vec<f64> = serde_json::from_str(&button.expect("GNOME")).expect("a place");
    if let [x, y] = button[..] {
        hand::click(hand::Place { x, y }, hand::Button::Left, 1);
    }
}

struct Portal(Child);

impl Drop for Portal {
    fn drop(&mut self) {
        let _ = self.0.kill().and_then(|()| self.0.wait());
    }
}

/// The portal wants to know who asks, and on GNOME the one that is there has started
/// before the desktop had a name.
fn introduce() -> Portal {
    let home = std::env::var("HOME").expect("a home");
    let folder = format!("{home}/.local/share/applications");
    let program = std::env::var("STAGE_APP").expect("the stage");
    let entry = format!("[Desktop Entry]\nType=Application\nName=Myntra Stage\nExec={program}\n");
    let file = format!("{folder}/io.github.link2theworld.myntra.stage.desktop");
    std::fs::create_dir_all(&folder)
        .and_then(|()| std::fs::write(file, entry))
        .expect("an entry");
    let portal = Command::new("/usr/libexec/xdg-desktop-portal")
        .arg("--replace")
        .spawn();
    sleep(Duration::from_secs(5));
    Portal(portal.expect("a portal"))
}
