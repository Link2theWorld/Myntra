//! How the stage is started a second time, by a link and at login, and that the one
//! that runs has it all.

#[cfg(target_os = "linux")]
#[path = "launch/linux.rs"]
mod desk;
#[cfg(target_os = "macos")]
#[path = "launch/macos.rs"]
mod desk;
#[cfg(windows)]
#[path = "launch/windows.rs"]
mod desk;

use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};
use std::thread::{self, sleep};
use std::time::{Duration, Instant};

use crate::look::windows_of;
use crate::stage::{Stage, eventually};
use crate::{Check, is_full};

pub const CHECKS: &[Check] = &[
    ("a link asks with the first picture", asks_at_once),
    ("many starts at once lose no link", many_starts),
    ("a second start is quick", second_is_quick),
    ("a second start brings it up", second_brings_it_up),
    ("broken links leave no trace", broken_links),
    ("the same link twice is one", same_link_twice),
    ("a file is shown in its folder", shown_in_its_folder),
    ("a start at login is known", at_login),
    ("the entry for the login works", desk::entry_works),
    ("the system opens the links", desk::system_opens_links),
    #[cfg(not(target_os = "linux"))]
    ("the settings of the system open", desk::settings_open),
    #[cfg(not(target_os = "linux"))]
    ("a copy elsewhere is the same Myntra", desk::copy_elsewhere),
    #[cfg(windows)]
    ("rights of an administrator are no wall", desk::other_rights),
    #[cfg(windows)]
    ("one on its way out is waited for", desk::waits_for_the_end),
    #[cfg(target_os = "linux")]
    ("an older version gets the links", desk::older_version),
    #[cfg(target_os = "linux")]
    ("a package needs no file of its own", desk::packaged),
    #[cfg(target_os = "linux")]
    ("what is gone is passed over", desk::gone),
];

/// A name that trips whoever forgets to quote it.
const ODD: &str = "我的 $app 50% x";

fn link(rest: &str) -> String {
    format!("myntra-stage://{rest}")
}

/// Written as Windows would write it again before it opens one.
fn add(number: usize) -> String {
    link(&format!("add/?n={number}"))
}

/// Until it ended, which a start that hands everything over does at once.
fn ended(mut start: Child) {
    let end = Instant::now() + Duration::from_secs(20);
    loop {
        if let Some(status) = start.try_wait().expect("a process of ours") {
            assert!(status.success(), "{status}");
            return;
        }
        if Instant::now() > end {
            let _ = start.kill();
            panic!("a second start stays");
        }
        sleep(Duration::from_millis(10));
    }
}

fn start_again(link: Option<&str>) -> Child {
    desk::again(link).spawn().expect("a second start")
}

fn next_link(stage: &mut Stage, patience: Duration) -> String {
    let came = stage.event("launch.link", patience);
    came["link"].as_str().expect("a link").to_owned()
}

/// What a start with these links leaves behind, with one more link to be sure that
/// everything before it has come.
fn links_until(stage: &mut Stage, last: &str) -> Vec<String> {
    let mut came = Vec::new();
    loop {
        let link = next_link(stage, Duration::from_secs(20));
        if link == last {
            return came;
        }
        came.push(link);
    }
}

fn asks_at_once() {
    let first = link("pair?code=1");
    let begin = Instant::now();
    let mut stage = Stage::started(desk::first(&[&first]));
    let shown = begin.elapsed();
    assert!(!windows_of(desk::pid(&stage)).is_empty(), "no window yet");
    stage.ask("launch.listen").expect("listen");
    assert_eq!(next_link(&mut stage, Duration::from_secs(1)), first);
    println!(
        "  {} ms after {} ms",
        begin.elapsed().as_millis(),
        shown.as_millis()
    );
}

/// From the first moment on, every 50 milliseconds.
fn many_starts() {
    let starts = if is_full() { 100 } else { 20 };
    let first = desk::first(&[]);
    let others = thread::spawn(move || {
        (0..starts)
            .map(|number| {
                sleep(Duration::from_millis(50));
                start_again(Some(&add(number)))
            })
            .collect::<Vec<_>>()
    });
    let mut stage = Stage::started(first);
    stage.ask("launch.listen").expect("listen");
    let others = others.join().expect("all of them started");
    for other in others {
        ended(other);
    }
    let mut came = Vec::new();
    for _ in 0..starts {
        came.push(next_link(&mut stage, Duration::from_secs(20)));
    }
    sleep(Duration::from_secs(1));
    assert!(!stage.heard("launch.link"), "one came twice");
    let different: BTreeSet<_> = came.iter().cloned().collect();
    assert_eq!(different, (0..starts).map(add).collect());
    let late = came
        .iter()
        .enumerate()
        .filter(|(at, link)| **link != add(*at));
    println!("  {} of {starts} came out of turn", late.count());
}

fn second_is_quick() {
    let mut stage = Stage::started(desk::first(&[]));
    stage.ask("launch.listen").expect("listen");
    sleep(Duration::from_secs(1));
    let mut took: Vec<_> = (0..7)
        .map(|number| {
            let begin = Instant::now();
            let other = start_again(Some(&add(number)));
            assert_eq!(next_link(&mut stage, Duration::from_secs(10)), add(number));
            let took = begin.elapsed().as_millis();
            ended(other);
            sleep(Duration::from_millis(200));
            took
        })
        .collect();
    took.sort_unstable();
    println!("  {took:?} ms");
    assert!(took[took.len() / 2] <= desk::QUICK, "{took:?}");
}

fn second_brings_it_up() {
    let mut stage = Stage::started(desk::first(&[]));
    let pid = desk::pid(&stage);
    stage.ask("launch.listen").expect("listen");
    for link in [None, Some(add(1))] {
        hide(&mut stage);
        eventually("no window", || windows_of(pid).is_empty());
        desk::with_the_keyboard(|| {
            ended(start_again(link.as_deref()));
            eventually("the window", || !windows_of(pid).is_empty());
            desk::assert_in_front(pid);
        });
    }
    assert_eq!(next_link(&mut stage, Duration::from_secs(1)), add(1));
}

/// For good, where no tray would bring it back.
fn hide(stage: &mut Stage) {
    stage
        .ask(r#"window.leaving {"leaving":true}"#)
        .expect("leaving");
    stage.ask("window.hide").expect("hide");
}

/// Hidden at first, which the real program leaves to a setting.
#[cfg(not(target_os = "macos"))]
fn at_login() {
    let flag = "--started-at-login";
    let mut stage = Stage::started(desk::first(&[flag]));
    assert_eq!(stage.ask("launch.startedAtLogin"), Ok(true.into()));
    hide(&mut stage);
    eventually("no window", || windows_of(stage.pid()).is_empty());
    // Once more at login is no wish to see it.
    ended(start_again(Some(flag)));
    sleep(Duration::from_secs(2));
    assert!(windows_of(stage.pid()).is_empty());
    drop(stage);
    let mut stage = Stage::started(desk::first(&[]));
    assert_eq!(stage.ask("launch.startedAtLogin"), Ok(false.into()));
}

#[cfg(target_os = "macos")]
use desk::at_login;

fn broken_links() {
    let long = link(&format!("add?secret={}", "k".repeat(17_000)));
    let bad = link("add?url=%zz%&key=secret");
    let good = link("add?key=secret&n=1");
    let mut stage = Stage::started(desk::first(&[&bad, "other://secret", &good]));
    stage.ask("launch.log").expect("the log");
    stage.ask("launch.listen").expect("listen");
    let came = links_until(&mut stage, &good);
    assert!(came.iter().all(|link| link.contains("url=")), "{came:?}");
    sleep(Duration::from_millis(1200));

    ended(start_again(Some(&long)));
    if let Some(mut garbled) = desk::garbled() {
        ended(garbled.spawn().expect("a start with no text in it"));
    }
    ended(start_again(Some(&bad)));
    ended(start_again(Some(&good)));
    let came = links_until(&mut stage, &good);
    assert!(came.iter().all(|link| link.contains("url=")), "{came:?}");

    let mut lines = Vec::new();
    while stage.heard("launch.log") {
        let line = stage.event("launch.log", Duration::ZERO);
        lines.push(line["text"].as_str().expect("a line").to_owned());
    }
    println!("  {lines:?}");
    assert!(
        lines
            .iter()
            .any(|line| line.ends_with("myntra-stage://add"))
    );
    assert!(lines.iter().any(|line| line.contains("TooLong")));
    assert!(lines.iter().all(|line| !line.contains("secret")));
}

fn same_link_twice() {
    let mut stage = Stage::started(desk::first(&[]));
    stage
        .ask(r#"launch.listen {"accept":false}"#)
        .expect("listen");
    let both = [0, 1].map(|code| start_again(Some(&link(&format!("pair?code={code}")))));
    both.into_iter().for_each(ended);
    next_link(&mut stage, Duration::from_secs(10));
    sleep(Duration::from_millis(1500));
    assert!(!stage.heard("launch.link"), "the same link came twice");

    // Nobody took it, so whoever listens next gets it, and only that one.
    stage.ask("launch.listen").expect("listen");
    next_link(&mut stage, Duration::from_secs(1));
    stage.ask("launch.listen").expect("listen");
    sleep(Duration::from_millis(500));
    assert!(!stage.heard("launch.link"), "it was accepted before");
}

fn shown_in_its_folder() {
    let folder = scratch("reveal").join(ODD);
    std::fs::create_dir_all(&folder).expect("a folder");
    let file = folder.join("the file 文件.txt");
    std::fs::write(&file, "here").expect("a file");
    let manager = desk::file_manager();
    let mut stage = Stage::started(desk::first(&[]));
    let order = |path: &Path| format!("launch.reveal {}", serde_json::json!({"path": path}));
    stage.ask(&order(&file)).expect("reveal");
    desk::assert_selected(&manager, &file);
    for missing in [
        folder.join("none"),
        PathBuf::from("relative"),
        PathBuf::new(),
    ] {
        let refused = stage.ask(&order(&missing)).unwrap_err();
        assert!(refused.starts_with("launch.no-such-file"), "{refused}");
    }
    desk::close(manager);
}

/// An empty folder of this name, and where it really is: Windows may give a short form.
fn scratch(name: &str) -> PathBuf {
    let folder = std::env::temp_dir().join(format!("myntra-probe-{name}"));
    // Windows lets go of a program a little after its end.
    eventually("no such folder", || {
        let _ = std::fs::remove_dir_all(&folder);
        !folder.exists()
    });
    std::fs::create_dir_all(&folder).expect("a folder");
    let folder = std::fs::canonicalize(folder).expect("a folder");
    let text = folder.to_str().expect("a name that is text");
    text.strip_prefix(r"\\?\").unwrap_or(text).into()
}

/// The whole program once more, in a folder with an odd name.
#[cfg_attr(target_os = "macos", allow(dead_code))]
fn copy_of(program: &Path) -> PathBuf {
    let from = program.parent().expect("a folder");
    let to = scratch("copy").join(ODD);
    copy_folder(from, &to);
    to.join(program.file_name().expect("a name"))
}

#[cfg_attr(target_os = "macos", allow(dead_code))]
fn copy_folder(from: &Path, to: &Path) {
    std::fs::create_dir_all(to).expect("a folder");
    for entry in std::fs::read_dir(from).expect("the program").flatten() {
        let to = to.join(entry.file_name());
        if entry.path().is_dir() {
            copy_folder(&entry.path(), &to);
        } else {
            std::fs::copy(entry.path(), to).expect("a copy");
        }
    }
}

fn output_of(mut command: Command) -> String {
    let output = command
        .output()
        .unwrap_or_else(|error| panic!("{command:?}: {error}"));
    let errors = String::from_utf8_lossy(&output.stderr);
    if !errors.trim().is_empty() {
        println!("  {command:?}: {}", errors.trim());
    }
    String::from_utf8_lossy(&output.stdout).trim().to_owned()
}
