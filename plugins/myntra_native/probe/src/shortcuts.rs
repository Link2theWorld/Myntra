//! Hotkeys as a hand on the keyboard finds them, in a program that is not in front.

mod every_key;

#[cfg(target_os = "linux")]
#[path = "shortcuts/linux.rs"]
mod system;
#[cfg(target_os = "macos")]
#[path = "shortcuts/macos.rs"]
mod system;
#[cfg(windows)]
#[path = "shortcuts/windows.rs"]
mod system;

use std::thread::sleep;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::stage::{Stage, eventually};
use crate::window::is_seen;

pub use system::CHECKS;

const SOON: Duration = Duration::from_secs(5);

/// A place on the keyboard, as USB has it and as this system has it.
#[derive(Clone, Copy, Debug)]
struct Place {
    usb: u32,
    code: u16,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Modifier {
    Control,
    Alt,
    Shift,
    Meta,
}

use Modifier::{Alt, Control, Shift};

impl Modifier {
    fn name(self) -> &'static str {
        match self {
            Self::Control => "control",
            Self::Alt => "alt",
            Self::Shift => "shift",
            Self::Meta => "meta",
        }
    }
}

const USUAL: &[Modifier] = &[Control, Alt];

fn hotkey(id: &str, place: Place, modifiers: &[Modifier]) -> Value {
    let modifiers: Vec<_> = modifiers.iter().map(|modifier| modifier.name()).collect();
    json!({"id": id, "key": place.usb, "modifiers": modifiers, "runs": "notifyOnly"})
}

fn listening() -> Stage {
    let mut stage = Stage::open(&[]);
    stage.ask("shortcuts.listen").expect("a listener");
    stage
}

fn apply(stage: &mut Stage, wanted: &[Value]) -> Vec<Value> {
    let results = stage
        .ask(&format!("shortcuts.apply {}", json!({"wanted": wanted})))
        .expect("the results");
    let results = results.as_array().expect("a list").clone();
    for result in &results {
        if !result["problem"].is_null() {
            println!("  {result}");
        }
    }
    results
}

fn problems(results: &[Value]) -> Vec<Option<&str>> {
    let problems = results.iter().map(|result| result["problem"].as_str());
    problems.collect()
}

fn check(stage: &mut Stage, candidate: &Value) -> Value {
    let found = stage.ask(&format!("shortcuts.check {candidate}"));
    found.expect("an answer")
}

fn heard(stage: &mut Stage) -> Vec<String> {
    sleep(Duration::from_millis(300));
    let heard = stage.ask("shortcuts.heard").expect("what it heard");
    let heard = heard.as_array().expect("a list");
    let names = heard.iter().filter_map(Value::as_str).map(str::to_owned);
    names.collect()
}

fn label(stage: &mut Stage, place: Place) -> String {
    let labels = stage.ask("shortcuts.keyLabels").expect("the labels");
    labels[place.usb.to_string()]
        .as_str()
        .unwrap_or_default()
        .to_owned()
}

/// Down and up again, with the modifiers around it.
fn press(place: Place, modifiers: &[Modifier]) {
    hold(place, modifiers, Duration::from_millis(50));
}

fn hold(place: Place, modifiers: &[Modifier], time: Duration) {
    for &modifier in modifiers {
        system::modifier(modifier, true);
    }
    system::key(place, modifiers, time);
    for &modifier in modifiers.iter().rev() {
        system::modifier(modifier, false);
    }
    sleep(Duration::from_millis(60));
}

/// Until the interface has said that it knows, and that it was the one.
fn time_of_press(stage: &mut Stage, place: Place, modifiers: &[Modifier], id: &str) -> Duration {
    for &modifier in modifiers {
        system::modifier(modifier, true);
    }
    sleep(Duration::from_millis(30));
    let pressed = Instant::now();
    system::key(place, modifiers, Duration::from_millis(1));
    let event = stage.event("shortcuts.pressed", SOON);
    let took = pressed.elapsed();
    for &modifier in modifiers.iter().rev() {
        system::modifier(modifier, false);
    }
    assert_eq!(event["id"], id);
    took
}

fn pressed_in_time(view: Place, start: Place) {
    let mut stage = listening();
    let wanted = [hotkey("view", view, USUAL), hotkey("start", start, USUAL)];
    assert_eq!(problems(&apply(&mut stage, &wanted)), [None, None]);
    let mut times = Vec::new();
    for _ in 0..10 {
        times.push(time_of_press(&mut stage, view, USUAL, "view"));
        times.push(time_of_press(&mut stage, start, USUAL, "start"));
    }
    times.sort();
    println!(
        "  from the key to the interface: {:?} to {:?}",
        times[0], times[19]
    );
    assert!(times[10] < Duration::from_millis(50));
    assert_eq!(heard(&mut stage).len(), 20);
}

fn held_counts_once(view: Place) {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", view, USUAL)]);
    hold(view, USUAL, Duration::from_millis(1500));
    assert_eq!(heard(&mut stage), ["view"]);
    press(view, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
}

fn nothing_less_and_nothing_more(view: Place, start: Place) {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", view, USUAL)]);
    press(view, &[Control]);
    press(view, &[Alt]);
    press(view, &[Control, Alt, Shift]);
    press(start, USUAL);
    assert_eq!(heard(&mut stage), [""; 0]);
    press(view, USUAL);
    assert_eq!(heard(&mut stage), ["view"]);
    assert!(apply(&mut stage, &[]).is_empty());
    press(view, USUAL);
    assert_eq!(heard(&mut stage), [""; 0]);
}

/// One of the two changes all the time. The other one may not miss a press.
fn others_stay(view: Place, start: Place, other: Place) {
    const ROUNDS: u32 = 150;
    let mut stage = listening();
    let view_key = hotkey("view", view, USUAL);
    let one = json!([view_key, hotkey("start", start, USUAL)]);
    let other = json!([view_key, hotkey("start", other, USUAL)]);
    apply(&mut stage, &[view_key]);
    let presses = std::thread::spawn(move || {
        for _ in 0..20 {
            press(view, USUAL);
        }
    });
    let order = json!({"one": one, "other": other, "rounds": ROUNDS});
    let speed = stage
        .ask(&format!("shortcuts.churn {order}"))
        .expect("the speed");
    println!("  usual, slow and worst in microseconds: {speed}");
    presses.join().expect("the presses");
    let heard = heard(&mut stage);
    assert_eq!(heard.iter().filter(|id| *id == "view").count(), 20);
    let slow = |of: &str| speed[of][1].as_f64().expect("a number");
    assert!(slow("stood") < slow("stoodAlone") + 10_000.0);
}

/// By itself: the interface only hears of it.
fn turns_the_window(view: Place) {
    let mut stage = listening();
    eventually("the window", || is_seen(&stage));
    let mut wanted = hotkey("view", view, USUAL);
    wanted["runs"] = "toggleWindow".into();
    apply(&mut stage, &[wanted]);
    stage.ask("window.hide").expect("hide");
    eventually("nothing", || !is_seen(&stage));
    press(view, USUAL);
    eventually("the window again", || is_seen(&stage));
    press(view, USUAL);
    eventually("nothing again", || !is_seen(&stage));
    assert_eq!(heard(&mut stage), ["view", "view"]);
}

/// Whether the ones of this program did not once run while there was nothing to do.
fn sleeps_soundly(view: Place, time_used: impl Fn(u32) -> Vec<(String, u64)>) {
    let mut stage = listening();
    apply(&mut stage, &[hotkey("view", view, USUAL)]);
    press(view, USUAL);
    // A thread that has done something that blocks stays around for 10 seconds.
    sleep(Duration::from_secs(12));
    let is_quiet = (0..4).any(|_| {
        let before = time_used(stage.pid());
        assert!(!before.is_empty(), "no thread is ours");
        sleep(Duration::from_secs(10));
        let after = time_used(stage.pid());
        println!("  {before:?}, and 10 seconds later {after:?}");
        before == after
    });
    assert!(is_quiet);
    assert_eq!(heard(&mut stage), ["view"]);
}
