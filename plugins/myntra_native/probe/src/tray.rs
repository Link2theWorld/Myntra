//! The tray as whoever sits in front of the computer finds it, with a hand on it.

#[cfg(target_os = "linux")]
#[path = "tray/linux.rs"]
mod system;
#[cfg(target_os = "macos")]
#[path = "tray/macos.rs"]
mod system;
#[cfg(windows)]
#[path = "tray/windows.rs"]
mod system;

use std::path::{MAIN_SEPARATOR_STR, absolute};
use std::thread::sleep;
use std::time::Duration;

use serde_json::{Value, json};

use crate::stage::{Stage, eventually};
use crate::window::is_seen;

pub use system::CHECKS;

fn plain(id: &str, label: &str) -> Value {
    json!({"id": id, "label": label})
}

fn line() -> Value {
    json!({"kind": "line"})
}

fn rows(show_keys: &str) -> Value {
    json!([
        {"id": "show", "label": "Show a_b & c", "shortcut": show_keys, "runs": "showWindow"},
        {"id": "recovery", "label": "Waiting", "enabled": false},
        plain("disconnect", "Disconnect"),
        line(),
        {"id": "route.global", "label": "Global", "kind": "tick", "ticked": true},
        {"id": "route.china", "label": "Direct", "kind": "tick"},
        line(),
        {"id": "more", "label": "More", "kind": "group", "children": [plain("deep", "Deep")]},
        plain("exit", "Exit"),
    ])
}

/// What comes after it: rows that are gone, new ones in between, and one switched off.
fn later_rows() -> Value {
    json!([
        plain("show", "Show"),
        plain("reconnect", "Reconnect"),
        plain("abandon", "Disconnect"),
        plain("pause", "Pause"),
        line(),
        {"id": "route.china", "label": "Direct", "kind": "tick", "ticked": true},
        {"id": "route.global", "label": "Global", "kind": "tick", "enabled": false},
        line(),
        plain("exit", "Exit"),
    ])
}

/// The rows of [`rows`] that can be clicked, and whether [`later_rows`] still has them.
const CLICKS: [(&str, &str, bool); 5] = [
    ("Show a_b & c", "show", true),
    ("Disconnect", "disconnect", false),
    ("Global", "route.global", false),
    ("Direct", "route.china", true),
    ("Exit", "exit", true),
];

fn picture(number: u8, label: &str, rows: &Value) -> Value {
    let (folder, kind) = if cfg!(windows) {
        ("windows", "ico")
    } else {
        ("unix", "png")
    };
    let icon = format!("assets/images/tray/{folder}/status_{number}.{kind}");
    let icon = absolute(icon.replace('/', MAIN_SEPARATOR_STR)).expect("a path");
    json!({"icon": icon, "label": label, "rows": rows})
}

fn present(stage: &mut Stage, picture: &Value) {
    let shown = stage.ask(&format!("tray.present {picture}"));
    assert_eq!(shown, Ok("shown".into()));
}

fn open_with(picture: &Value) -> Stage {
    let mut stage = Stage::open(&[]);
    stage.ask("tray.listen").expect("a listener");
    present(&mut stage, picture);
    stage
}

/// Hidden for good, as it may be where the tray can bring it back, and then it does.
fn comes_back(stage: &mut Stage, through_the_tray: impl FnOnce()) {
    eventually("the window", || is_seen(stage));
    stage.ask("window.hide").expect("hide");
    eventually("nothing", || !is_seen(stage));
    let hidden = stage.ask("window.snapshot").expect("the snapshot");
    assert_eq!(hidden["minimized"], false, "{hidden}");
    through_the_tray();
    eventually("the window again", || is_seen(stage));
}

/// The clicks and choices that the interface has been told of since the last time.
fn heard(stage: &mut Stage) -> Vec<String> {
    let heard = stage.ask("tray.heard").expect("what it heard");
    let heard = heard.as_array().expect("a list");
    let names = heard.iter().filter_map(Value::as_str).map(str::to_owned);
    names.collect()
}

fn expect_heard(stage: &mut Stage, expected: &[&str]) {
    sleep(Duration::from_millis(700));
    assert_eq!(heard(stage), expected);
}
