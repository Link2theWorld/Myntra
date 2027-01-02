//! Looks at the stage from outside, and believes that rather than what the stage says.
//! `myntra_probe <part> [check]`, with the path of the program in `STAGE_APP`. It
//! changes the computer it runs on, so it runs on a GitHub runner only.

mod hand;
mod look;
mod stage;

mod channel;
mod helper;
mod icons;
mod launch;
mod network;
mod proxy;
mod shortcuts;
mod skeleton;
mod tray;
mod window;

use std::panic::catch_unwind;
use std::process::ExitCode;

pub type Check = (&'static str, fn());

const PARTS: &[(&str, &[Check])] = &[
    ("channel", channel::CHECKS),
    ("helper", helper::CHECKS),
    ("icons", icons::CHECKS),
    ("launch", launch::CHECKS),
    ("network", network::CHECKS),
    ("proxy", proxy::CHECKS),
    ("shortcuts", shortcuts::CHECKS),
    ("skeleton", skeleton::CHECKS),
    ("tray", tray::CHECKS),
    ("window", window::CHECKS),
];

/// What a push does without. `CHECKS=full` has them all, and so has asking by name.
const LONG: &[&str] = &[
    "a core that pauses for five minutes",
    "a browser that is opened later",
    "two hundred clicks",
    "the watcher is small",
    "every key there is",
    "with nothing to do nothing wakes up",
    "nothing wakes up on Wayland",
    "the menu is quick",
    "the numbers move nothing",
    "the keyboard reaches it",
    "it stays where it was put",
    "the menu opens while the interface is busy",
    "the menu is dark where apps are",
    "nobody waits for Explorer",
    "the size a user gave it comes back",
    "it is never black or see-through",
    "the title bar maximizes",
    "a hole in the title bar stays put",
    "a signal is a request to quit",
    "maximized leaves the taskbar",
    "every part of the frame is known",
    "the top edge can be dragged",
    "the menu of the window opens",
    "the Dock keeps no icon",
    "hiding leaves full screen first",
    "a double click obeys the settings",
    "a minute of dragging does no harm",
];

pub fn is_full() -> bool {
    std::env::var("CHECKS").is_ok_and(|checks| checks == "full")
}

fn main() -> ExitCode {
    let mut arguments = std::env::args().skip(1);
    let part = arguments.next().unwrap_or_default();
    let only = arguments.next();
    let Some((_, checks)) = PARTS.iter().find(|(name, _)| *name == part) else {
        let names: Vec<_> = PARTS.iter().map(|(name, _)| *name).collect();
        eprintln!("which part? one of {}", names.join(", "));
        return ExitCode::from(2);
    };
    if std::env::var_os("GITHUB_ACTIONS").is_none() {
        eprintln!("this changes the computer, so it runs on a GitHub runner only");
        return ExitCode::from(2);
    }
    let mut failed = 0;
    for (name, check) in *checks {
        let is_wanted = match &only {
            Some(only) => name.contains(only.as_str()),
            None => is_full() || !LONG.contains(name),
        };
        if !is_wanted {
            continue;
        }
        let is_ok = catch_unwind(check).is_ok();
        println!("{part} {name}: {}", if is_ok { "ok" } else { "FAILED" });
        failed += i32::from(!is_ok);
    }
    ExitCode::from(u8::from(failed > 0))
}
