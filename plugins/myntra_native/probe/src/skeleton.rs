//! The parts that every other check stands on.

use std::thread::sleep;
use std::time::Duration;

use crate::Check;
use crate::look::windows_of;
use crate::stage::{Stage, command, eventually};

pub const CHECKS: &[Check] = &[
    ("the library answers", library_answers),
    ("the fakes answer", fakes_answer),
    ("a call over the bridge is cheap", a_call_is_cheap),
    ("there is a window", there_is_a_window),
    ("a window nobody sees is not drawn", unseen_is_not_drawn),
    ("an early task needs no window", early_task),
];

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

/// In microseconds. A runner is slow and draws without a graphics card, so the limits
/// only catch a call that waits for something: a timer, a frame, another thread's turn.
fn a_call_is_cheap() {
    let mut stage = Stage::open(&[]);
    let speed = stage.ask("skeleton.speed").expect("the speed");
    println!("  {speed}");
    assert!(speed["straight"].as_f64() < Some(50.0));
    assert!(speed["still"]["middle"].as_f64() < Some(1000.0));
    assert!(speed["drawing"]["middle"].as_f64() < Some(5000.0));
}

fn there_is_a_window() {
    let stage = Stage::open(&[]);
    eventually("a window of some size", || {
        windows_of(stage.pid())
            .iter()
            .any(|window| window.width > 300.0 && window.height > 200.0)
    });
}

fn unseen_is_not_drawn() {
    let mut stage = Stage::open(&["--fake"]);
    let mut drawn = |order: &str| {
        stage.ask(order).expect("the order");
        sleep(Duration::from_millis(300));
        stage.ask("window.frames").expect("the frames so far");
        sleep(Duration::from_secs(1));
        let frames = stage.ask("window.frames").expect("the frames");
        println!("  {order}: {frames}");
        frames["drawn"].as_u64().expect("a number")
    };
    assert!(drawn(r#"window.pretend {"visible":true}"#) > 10);
    assert_eq!(drawn(r#"window.pretend {"visible":false}"#), 0);
    assert!(drawn(r#"window.pretend {"visible":true}"#) > 10);
    assert_eq!(
        drawn(r#"window.pretend {"visible":true,"minimized":true}"#),
        0
    );
    assert!(drawn(r#"window.pretend {"visible":true}"#) > 10);
    assert_eq!(
        drawn(r#"window.pretend {"visible":true,"screenDark":true}"#),
        0
    );
}

/// Comes back by itself, where a start with an interface would stay.
fn early_task() {
    let output = command(&["--clear-stale-proxy"])
        .output()
        .expect("the program");
    assert!(output.status.code().is_some(), "{:?}", output.status);
}
