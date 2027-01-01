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
    for (name, check) in checks
        .iter()
        .filter(|(name, _)| only.as_deref().is_none_or(|only| name.contains(only)))
    {
        let is_ok = catch_unwind(check).is_ok();
        println!("{part} {name}: {}", if is_ok { "ok" } else { "FAILED" });
        failed += i32::from(!is_ok);
    }
    ExitCode::from(u8::from(failed > 0))
}
