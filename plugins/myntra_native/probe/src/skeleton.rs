//! The parts that every other check stands on.

use std::path::Path;
use std::thread::sleep;
use std::time::Duration;

use crate::Check;
use crate::hand::{self, Button, Place};
use crate::look::{Seen, windows_of};
use crate::stage::{Stage, command, eventually};

pub const CHECKS: &[Check] = &[
    ("the library names no folder", names_no_folder),
    ("the library answers", library_answers),
    ("the fakes answer", fakes_answer),
    ("a call over the bridge is cheap", a_call_is_cheap),
    ("there is a window", there_is_a_window),
    ("the mouse gets there", mouse_gets_there),
    ("a drag takes the window along", drag_moves_it),
    ("a window nobody sees is not drawn", unseen_is_not_drawn),
    ("an early task needs no window", early_task),
];

/// Of the computer it was built on, which is the one that builds this.
fn names_no_folder() {
    let app = Path::new(command(&[]).get_program()).to_owned();
    let folder = app.parent().expect("a folder");
    let library = folder.join(if cfg!(target_os = "macos") {
        "../Frameworks/myntra_native.framework/Versions/A/myntra_native"
    } else if cfg!(windows) {
        "myntra_native.dll"
    } else {
        "lib/libmyntra_native.so"
    });
    let library = std::fs::read(library).expect("the library");
    let checkout = Path::new(env!("CARGO_MANIFEST_DIR")).ancestors().nth(3);
    let checkout = checkout.and_then(Path::to_str);
    let folders = [option_env!("HOME"), option_env!("USERPROFILE"), checkout];
    for folder in folders
        .into_iter()
        .flatten()
        .filter(|folder| folder.len() > 3)
    {
        for way in [folder.to_owned(), folder.replace('\\', "/")] {
            let times = library
                .windows(way.len())
                .filter(|part| part.eq_ignore_ascii_case(way.as_bytes()))
                .count();
            assert_eq!(times, 0, "{way}");
        }
    }
}

fn library_answers() {
    let mut stage = Stage::open(&[]);
    let read = stage.ask("diagnostics.read").expect("diagnostics");
    assert!(read["hosts"].is_u64(), "{read}");
}

fn fakes_answer() {
    let mut stage = Stage::open(&["--fake"]);
    let shown = stage.ask(r#"tray.present {"icon":"/a.png"}"#);
    assert_eq!(shown, Ok("shown".into()));
    assert_eq!(stage.ask("proxy.inspect"), Ok("notHeld".into()));
    stage.ask("network.watch").expect("the network");
    let moment = stage.event("network.moment", Duration::from_secs(5));
    assert_eq!(moment["phase"], "baseline");
}

/// In microseconds. What Flutter takes for any turn, a millisecond on Linux, is not
/// the bridge's, so the way there and back is held against a turn of Flutter alone.
fn a_call_is_cheap() {
    let mut stage = Stage::open(&[]);
    let speed = stage.ask("skeleton.speed").expect("the speed");
    println!("  {speed}");
    let middle = |of: &str| speed[of]["middle"].as_f64().expect("a number");
    assert!(speed["straight"].as_f64() < Some(50.0));
    assert!(middle("still") < middle("alone") + 300.0);
}

fn there_is_a_window() {
    let stage = Stage::open(&[]);
    eventually("a window of some size", || {
        windows_of(stage.pid())
            .iter()
            .any(|window| window.width > 300.0 && window.height > 200.0)
    });
}

fn window_in_front(stage: &Stage) -> Seen {
    eventually("a window", || !windows_of(stage.pid()).is_empty());
    hand::raise(stage.pid());
    windows_of(stage.pid()).swap_remove(0)
}

/// Where `hand` clicks is where `look` saw it, and what the stage says it got.
fn mouse_gets_there() {
    let mut stage = Stage::open(&[]);
    stage.ask("skeleton.presses").expect("the presses");
    let window = window_in_front(&stage);
    let middle = Place {
        x: window.left + window.width / 2.0,
        y: window.top + window.height / 2.0,
    };
    hand::click(middle, Button::Left, 1);
    hand::click(middle, Button::Right, 1);
    let patience = Duration::from_secs(5);
    for buttons in [1, 2] {
        let press = stage.event("skeleton.pressed", patience);
        println!("  {window:?} {press}");
        assert_eq!(press["buttons"], buttons);
        let x = press["x"].as_f64().expect("a number");
        let y = press["y"].as_f64().expect("a number");
        assert!((x - window.width / 2.0).abs() < 20.0);
        // Windows counts the handle below the picture as part of the window.
        assert!((window.height / 2.0 - y).abs() < 20.0);
    }
}

/// By the title bar, which is at the top of the picture.
fn drag_moves_it() {
    let stage = Stage::open(&[]);
    let before = window_in_front(&stage);
    let from = Place {
        x: before.left + before.width / 2.0,
        y: before.top + 20.0,
    };
    let to = Place {
        x: from.x + 60.0,
        y: from.y + 40.0,
    };
    hand::drag(from, to);
    let after = windows_of(stage.pid()).swap_remove(0);
    println!("  {before:?} to {after:?}");
    // GTK takes the first few points for a hand that is not steady.
    assert!((45.0..=61.0).contains(&(after.left - before.left)));
    assert!((30.0..=41.0).contains(&(after.top - before.top)));
}

fn unseen_is_not_drawn() {
    let mut stage = Stage::open(&["--fake"]);
    for unseen in [
        r#"{"visible":false}"#,
        r#"{"visible":true,"minimized":true}"#,
        r#"{"visible":true,"screenDark":true}"#,
    ] {
        pretend(&mut stage, r#"{"visible":true}"#);
        let is_drawn = (0..3).any(|_| drawn_in_a_second(&mut stage) > 10);
        assert!(is_drawn, "not even in the third second");
        pretend(&mut stage, unseen);
        // One that was asked for while it could be seen cannot be called back.
        assert!(drawn_in_a_second(&mut stage) <= 1, "{unseen}");
        assert_eq!(drawn_in_a_second(&mut stage), 0, "{unseen}");
    }
}

fn pretend(stage: &mut Stage, window: &str) {
    let order = format!("window.pretend {window}");
    stage.ask(&order).expect("the order");
    stage.ask("window.frames").expect("the frames so far");
    println!("  {window}");
}

fn drawn_in_a_second(stage: &mut Stage) -> u64 {
    sleep(Duration::from_secs(1));
    let frames = stage.ask("window.frames").expect("the frames");
    println!("    {frames}");
    frames["drawn"].as_u64().expect("a number")
}

/// Comes back by itself, where a start with an interface would stay.
fn early_task() {
    let output = command(&["--clear-stale-proxy"])
        .output()
        .expect("the program");
    assert!(output.status.code().is_some(), "{:?}", output.status);
}
