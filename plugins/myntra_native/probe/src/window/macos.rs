use std::process::Command;
use std::thread::sleep;
use std::time::{Duration, Instant};

use objc2::rc::Retained;
use objc2::{class, msg_send};
use objc2_foundation::{
    NSAppleEventDescriptor, NSAppleEventSendOptions, NSDistributedNotificationCenter, NSString,
};
use serde_json::json;

use super::{SPOT, open, placement, seen, shown, snapshot, until};
use crate::hand::{self, Button, Place};
use crate::look::{Seen, windows_of};
use crate::stage::{Stage, eventually};

pub fn grip() -> f64 {
    -2.0
}
/// The app has to become the active one first, for which there is half a second.
pub const SHOWING: Duration = Duration::from_millis(500);
pub const DOUBLE_CLICK_MAXIMIZES: bool = true;

fn run(program: &str, arguments: &[&str]) -> String {
    let output = Command::new(program)
        .args(arguments)
        .output()
        .unwrap_or_else(|error| panic!("{program}: {error}"));
    let errors = String::from_utf8_lossy(&output.stderr);
    if !errors.trim().is_empty() {
        println!("  {program}: {}", errors.trim());
    }
    String::from_utf8_lossy(&output.stdout).trim().to_owned()
}

fn script(text: &str) -> String {
    run("osascript", &["-e", text])
}

pub fn is_in_front(pid: u32) -> Option<bool> {
    let front = run("lsappinfo", &["front"]);
    let found = run("lsappinfo", &["info", "-only", "pid", &front]);
    Some(found.ends_with(&format!("={pid}")))
}

/// Nobody needs a leave for that here.
pub fn hand_over(_pid: u32) {}

/// Another program in front of it.
pub struct Cover;

pub fn cover(_over: [f64; 4]) -> Option<Cover> {
    run("open", &["-a", "Calculator"]);
    sleep(Duration::from_secs(3));
    Some(Cover)
}

impl Drop for Cover {
    fn drop(&mut self) {
        run("killall", &["Calculator"]);
    }
}

pub struct Lock;

fn say(name: &str) {
    let center = NSDistributedNotificationCenter::defaultCenter();
    // SAFETY: a name alone, with nothing that goes along with it.
    unsafe {
        center.postNotificationName_object_userInfo_deliverImmediately(
            &NSString::from_str(name),
            None,
            None,
            true,
        );
    }
}

pub fn lock(_pid: u32) -> Option<Lock> {
    say("com.apple.screenIsLocked");
    Some(Lock)
}

impl Drop for Lock {
    fn drop(&mut self) {
        say("com.apple.screenIsUnlocked");
    }
}

/// From a picture of that one place.
pub fn color_at(at: Place) -> Option<[u8; 3]> {
    let file = std::env::temp_dir().join("myntra-probe.bmp");
    let _ = std::fs::remove_file(&file);
    let area = format!("-R{},{},2,2", at.x.round(), at.y.round());
    let path = file.to_string_lossy().into_owned();
    run("screencapture", &["-x", "-tbmp", &area, &path]);
    let picture = std::fs::read(&file).ok()?;
    let start = u32::from_le_bytes(picture.get(10..14)?.try_into().ok()?) as usize;
    let [blue, green, red] = picture.get(start..start + 3)?.try_into().ok()?;
    Some([red, green, blue])
}

/// The red light, by what the accessibility of the window says.
pub fn close(window: &Seen, pid: u32) {
    let before = windows_of(pid).len();
    hand::click(
        Place {
            x: window.left + 16.0,
            y: window.top + 16.0,
        },
        Button::Left,
        1,
    );
    println!("  {before} windows, and a click on the red light");
}

fn icons_in_the_dock() -> String {
    script(
        r#"tell application "System Events" to get name of every UI element of list 1 of process "Dock""#,
    )
}

/// What the Dock itself shows, after fifty times there and away again.
pub fn dock() {
    let mut stage = open(&placement(SPOT));
    for _ in 0..50 {
        stage.ask("window.show").expect("show");
        sleep(Duration::from_millis(200));
        stage.ask("window.hide").expect("hide");
        sleep(Duration::from_millis(100));
    }
    sleep(Duration::from_secs(2));
    let icons = icons_in_the_dock();
    println!("  {icons}");
    assert!(icons.contains("Finder"), "the Dock did not say");
    assert!(!icons.contains("yntra"), "an icon is left behind");
    stage.ask("window.show").expect("show");
    sleep(Duration::from_secs(2));
    let icons = icons_in_the_dock();
    assert_eq!(icons.matches("yntra").count(), 1, "{icons}");
}

pub fn quitting() {
    let mut stage = shown(&placement(SPOT));
    let quit = |stage: &Stage| {
        let pid = stage.pid();
        std::thread::spawn(move || {
            let text = format!(
                r#"tell application "System Events" to tell (first process whose unix id is {pid}) to keystroke "q" using command down"#
            );
            println!("  {}", script(&text));
        })
    };
    stage
        .ask(r#"window.listen {"leave":false,"after":400}"#)
        .expect("listen");
    let asking = quit(&stage);
    let asked = stage.event("window.quitAsked", Duration::from_secs(10));
    assert_eq!(asked["reason"], "user");
    stage.event("window.answered", Duration::from_secs(5));
    let _ = asking.join();
    sleep(Duration::from_secs(1));
    // It is as it was, and can be asked again.
    stage.ask("window.hide").expect("hide");
    stage.ask("window.show").expect("show");
    stage
        .ask(r#"window.listen {"leave":true,"after":400}"#)
        .expect("listen");
    let asking = quit(&stage);
    stage.event("window.quitAsked", Duration::from_secs(10));
    assert!(stage.has_left(Duration::from_secs(5)));
    let _ = asking.join();
}

/// As the login window asks it, with the reason that only it gives.
pub fn session_ends() {
    let code = |letters: &[u8; 4]| u32::from_be_bytes(*letters);
    let mut stage = shown(&placement(SPOT));
    let pid = i32::try_from(stage.pid()).expect("a process id");
    stage
        .ask(r#"window.listen {"leave":false,"after":400}"#)
        .expect("listen");
    let asking = std::thread::spawn(move || {
        let to = NSAppleEventDescriptor::descriptorWithProcessIdentifier(pid);
        let reason = NSAppleEventDescriptor::descriptorWithEnumCode(code(b"logo"));
        // SAFETY: both methods with the arguments that Foundation documents; -1 lets it
        // number the answer.
        let event: Retained<NSAppleEventDescriptor> = unsafe {
            let event: Retained<NSAppleEventDescriptor> = msg_send![
                class!(NSAppleEventDescriptor),
                appleEventWithEventClass: code(b"aevt"),
                eventID: code(b"quit"),
                targetDescriptor: &*to,
                returnID: -1_i16,
                transactionID: 0_i32
            ];
            let _: () = msg_send![
                &event,
                setAttributeDescriptor: &*reason,
                forKeyword: code(b"why?")
            ];
            event
        };
        let options =
            NSAppleEventSendOptions::WaitForReply | NSAppleEventSendOptions::NeverInteract;
        event
            .sendEventWithOptions_timeout_error(options, 10.0)
            .map(|_| ())
            .map_err(|error| error.to_string())
    });
    let asked = stage.event("window.quitAsked", Duration::from_secs(10));
    assert_eq!(asked["reason"], "session");
    stage.event("window.answered", Duration::from_secs(5));
    println!("  {:?}", asking.join());
    sleep(Duration::from_secs(1));
    assert_eq!(snapshot(&mut stage)["visible"], true);
}

pub fn full_screen() {
    let mut stage = shown(&placement(SPOT));
    let before = seen(&stage);
    let pid = stage.pid();
    let text = format!(
        r#"tell application "System Events" to tell (first process whose unix id is {pid}) to set value of attribute "AXFullScreen" of window 1 to true"#
    );
    println!("  {}", script(&text));
    until(&mut stage, "full screen", |now| now["fullScreen"] == true);
    sleep(Duration::from_secs(2));
    stage.ask("window.hide").expect("hide");
    eventually("nothing", || windows_of(pid).is_empty());
    let now = until(&mut stage, "hidden", |now| now["visible"] == false);
    assert_eq!(now["fullScreen"], false);
    stage.ask("window.show").expect("show");
    sleep(Duration::from_secs(2));
    println!("  {before:?} to {:?}", seen(&stage));
    assert_eq!(seen(&stage), before);
}

pub fn double_click() {
    let set = |action: &str| {
        run(
            "defaults",
            &["write", "-g", "AppleActionOnDoubleClick", "-string", action],
        );
    };
    for action in ["None", "Minimize", "Maximize"] {
        set(action);
        sleep(Duration::from_secs(1));
        let mut stage = shown(&placement(SPOT));
        let bar = super::middle_of_the_bar(&seen(&stage));
        hand::click(bar, Button::Left, 2);
        sleep(Duration::from_secs(2));
        let now = snapshot(&mut stage);
        println!("  {action}: {now}");
        assert_eq!(now["minimized"], action == "Minimize");
        assert_eq!(now["maximized"], action == "Maximize");
    }
    run("defaults", &["delete", "-g", "AppleActionOnDoubleClick"]);
}

pub fn runner() {
    let mut stage = open(&json!({}));
    sleep(Duration::from_secs(2));
    assert!(
        windows_of(stage.pid()).is_empty(),
        "the window shows itself"
    );
    stage.ask("window.show").expect("show");
    stage.ask("window.hide").expect("hide");
    // Opened again, as with a click on its icon.
    let pid = stage.pid();
    let bundle = std::env::var("STAGE_APP").expect("the stage");
    let bundle = bundle.split("/Contents/").next().unwrap_or_default();
    let start = Instant::now();
    run("open", &[bundle]);
    eventually("the window", || !windows_of(pid).is_empty());
    println!(
        "  back {} ms after it was opened",
        start.elapsed().as_millis()
    );
    stage.ask("window.hide").expect("hide");
    sleep(Duration::from_secs(1));
    snapshot(&mut stage);
}
