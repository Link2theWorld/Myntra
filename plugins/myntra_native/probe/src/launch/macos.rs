use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;
use std::thread::{self, sleep};
use std::time::{Duration, Instant};

use objc2::rc::Retained;
use objc2::{class, msg_send};
use objc2_app_kit::{NSWorkspace, NSWorkspaceOpenConfiguration};
use objc2_foundation::{NSAppleEventDescriptor, NSArray, NSString, NSURL};

use super::{ODD, add, next_link, output_of, scratch};
use crate::stage::{Stage, eventually};

/// In milliseconds. Most of it is the system's, which passes the link on.
pub const QUICK: u128 = 500;

const RUNNING: &str = "Links.app/Contents/MacOS/myntra_stage";

fn run(program: &str, arguments: &[&str]) -> String {
    let mut command = Command::new(program);
    command.args(arguments);
    output_of(command)
}

struct Place {
    app: PathBuf,
    /// Two pipes, and the mark that says that the next start gets them.
    desk: PathBuf,
}

/// The stage as an app that claims the links, which only the system starts. It has no
/// input and output of ours then, so its program is a script that gives it some.
fn place() -> &'static Place {
    static PLACE: OnceLock<Place> = OnceLock::new();
    PLACE.get_or_init(|| {
        let desk = scratch("desk");
        let app = applications().join(ODD).join("Stage Links.app");
        let program = PathBuf::from(std::env::var_os("STAGE_APP").expect("STAGE_APP"));
        copy(program.ancestors().nth(3).expect("an app"), &app);
        for pipe in ["in", "out", "idle"] {
            run("mkfifo", &[text(&desk.join(pipe))]);
        }
        let script = format!(
            "#!/bin/sh\n\
             desk='{}'\n\
             stage=\"$(dirname \"$0\")/myntra_stage\"\n\
             if mv \"$desk/first\" \"$desk/taken\" 2>/dev/null; then\n\
             exec \"$stage\" \"$@\" <\"$desk/in\" >\"$desk/out\"\n\
             fi\n\
             exec \"$stage\" \"$@\" <>\"$desk/idle\" >/dev/null\n",
            desk.display()
        );
        let relay = app.join("Contents/MacOS/relay");
        std::fs::write(&relay, script).expect("the script");
        run("chmod", &["755", text(&relay)]);
        let plist = app.join("Contents/Info.plist");
        for change in [
            "Set :CFBundleExecutable relay",
            // A script does not say what it runs on, and the system would ask.
            "Add :LSArchitecturePriority array",
            "Add :LSArchitecturePriority:0 string arm64",
            "Add :CFBundleURLTypes array",
            "Add :CFBundleURLTypes:0 dict",
            "Add :CFBundleURLTypes:0:CFBundleTypeRole string Viewer",
            "Add :CFBundleURLTypes:0:CFBundleURLName string myntra-stage",
            "Add :CFBundleURLTypes:0:CFBundleURLSchemes array",
            "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string myntra-stage",
        ] {
            run("/usr/libexec/PlistBuddy", &["-c", change, text(&plist)]);
        }
        for part in [app.join("Contents/MacOS/myntra_stage"), app.clone()] {
            run("codesign", &["--force", "--sign", "-", text(&part)]);
        }
        register(&app);
        Place { app, desk }
    })
}

/// Where the system looks for an app that opens a link.
fn applications() -> PathBuf {
    let folder = PathBuf::from(std::env::var_os("HOME").expect("a home")).join("Applications");
    let _ = std::fs::remove_dir_all(folder.join(ODD));
    folder
}

fn text(path: &Path) -> &str {
    path.to_str().expect("a name that is text")
}

fn copy(from: &Path, to: &Path) {
    std::fs::create_dir_all(to.parent().expect("a folder")).expect("a folder");
    run("ditto", &[text(from), text(to)]);
}

fn register(app: &Path) {
    run(
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
        &["-f", text(app)],
    );
}

fn processes() -> Vec<u32> {
    run("pgrep", &["-f", RUNNING])
        .lines()
        .filter_map(|line| line.parse().ok())
        .collect()
}

/// Carries the orders and the answers, once somebody has started the app.
fn relay(start: &str) -> Command {
    let place = place();
    // The system has started the last one, so it is no child that goes with its stage.
    run("pkill", &["-KILL", "-f", RUNNING]);
    eventually("nothing of the last one", || processes().is_empty());
    std::fs::write(place.desk.join("first"), "").expect("the mark");
    let mut command = Command::new("/bin/sh");
    // Opened for both ways, the pipe has no need to wait for the other side.
    command
        .arg("-c")
        .arg(format!(
            "cat \"$DESK/out\" & {start} exec cat 1<>\"$DESK/in\""
        ))
        .arg("relay")
        .env("DESK", &place.desk)
        .env("APP", &place.app);
    command
}

pub fn first(links: &[&str]) -> Command {
    let mut command = relay("open -a \"$APP\" \"$@\" </dev/null &");
    command.args(links);
    command
}

pub fn again(link: Option<&str>) -> Command {
    let mut command = Command::new("open");
    match link {
        Some(link) => command.arg(link),
        None => command.arg("-a").arg(&place().app),
    };
    command
}

pub fn pid(_stage: &Stage) -> u32 {
    let processes = processes();
    assert_eq!(processes.len(), 1, "{processes:?}");
    processes[0]
}

/// A link is always text here.
pub fn garbled() -> Option<Command> {
    None
}

pub fn with_the_keyboard<T>(work: impl FnOnce() -> T) -> T {
    work()
}

fn fact_of(pid: &str, fact: &str) -> String {
    run("lsappinfo", &["info", "-only", fact, pid])
}

pub fn assert_in_front(pid: u32) {
    eventually("the app in front", || {
        let front = run("lsappinfo", &["front"]);
        fact_of(&front, "pid").ends_with(&format!("={pid}"))
    });
}

pub struct FileManager;

pub fn file_manager() -> FileManager {
    FileManager
}

pub fn assert_selected(_manager: &FileManager, file: &Path) {
    let script =
        "tell application \"Finder\" to get POSIX path of ((item 1 of (get selection)) as alias)";
    eventually("the file is selected", || {
        Path::new(&run("osascript", &["-e", script])) == file
    });
}

pub fn close(_manager: FileManager) {
    run(
        "osascript",
        &["-e", "tell application \"Finder\" to close windows"],
    );
}

const fn code(letters: &[u8; 4]) -> u32 {
    u32::from_be_bytes(*letters)
}

/// As the system opens what it has in its list for the login.
fn open_as_login_item() {
    let to = NSAppleEventDescriptor::nullDescriptor();
    let login = NSAppleEventDescriptor::descriptorWithEnumCode(code(b"lgit"));
    // SAFETY: both methods with the arguments that Foundation documents; -1 lets it
    // number the answer.
    let event: Retained<NSAppleEventDescriptor> = unsafe {
        let event: Retained<NSAppleEventDescriptor> = msg_send![
            class!(NSAppleEventDescriptor),
            appleEventWithEventClass: code(b"aevt"),
            eventID: code(b"oapp"),
            targetDescriptor: &*to,
            returnID: -1_i16,
            transactionID: 0_i32
        ];
        let _: () = msg_send![&event, setParamDescriptor: &*login, forKeyword: code(b"prdt")];
        event
    };
    let configuration = NSWorkspaceOpenConfiguration::configuration();
    configuration.setAppleEvent(Some(&event));
    configuration.setActivates(false);
    configuration.setArguments(&NSArray::from_retained_slice(&[NSString::from_str(
        "--closed",
    )]));
    let app = NSURL::fileURLWithPath(&NSString::from_str(text(&place().app)));
    NSWorkspace::sharedWorkspace().openApplicationAtURL_configuration_completionHandler(
        &app,
        &configuration,
        None,
    );
}

/// The Dock shows every program that is not one of these.
fn has_dock_icon(pid: u32) -> bool {
    !fact_of(&pid.to_string(), "ApplicationType").contains("UIElement")
}

pub fn at_login() {
    for _ in 0..5 {
        let command = relay("");
        let begin = Instant::now();
        let watching = thread::spawn(move || {
            sleep(Duration::from_millis(300));
            open_as_login_item();
            let pid = loop {
                if let [pid] = processes()[..] {
                    break pid;
                }
                assert!(
                    begin.elapsed() < Duration::from_secs(20),
                    "it did not start"
                );
            };
            let there = Instant::now();
            while has_dock_icon(pid) {
                assert!(there.elapsed() < Duration::from_secs(5), "the icon stays");
            }
            there.elapsed()
        });
        let mut stage = Stage::started(command);
        assert_eq!(stage.ask("launch.startedAtLogin"), Ok(true.into()));
        let icon = watching.join().expect("the icon goes");
        println!("  an icon for {} ms at most", icon.as_millis());
        assert!(!icons_in_the_dock().contains("yntra"));
        // A window brings it back.
        stage.ask("window.open {}").expect("open");
        stage.ask("window.show").expect("show");
        let pid = pid(&stage);
        eventually("the icon", || has_dock_icon(pid));
    }
    let mut stage = Stage::started(first(&[]));
    assert_eq!(stage.ask("launch.startedAtLogin"), Ok(false.into()));
    assert!(has_dock_icon(pid(&stage)));
}

fn icons_in_the_dock() -> String {
    run(
        "osascript",
        &[
            "-e",
            r#"tell application "System Events" to get name of every UI element of list 1 of process "Dock""#,
        ],
    )
}

pub fn entry_works() {
    let mut stage = Stage::started(first(&[]));
    assert_eq!(stage.ask("launch.readAutostart"), Ok("off".into()));
    let reconcile = r#"launch.reconcileAutostart {"wanted":true,"lastWritten":"6.0.0"}"#;
    assert_eq!(stage.ask(reconcile), Ok("off".into()));
    let begin = Instant::now();
    let on = stage.ask(r#"launch.writeAutostart {"on":true}"#);
    println!("  {on:?} after {} ms", begin.elapsed().as_millis());
    let on = on.expect("the entry");
    assert!(on == "on" || on == "needsApproval", "{on}");
    let begin = Instant::now();
    assert_eq!(stage.ask("launch.readAutostart"), Ok(on));
    println!("  read in {} us", begin.elapsed().as_micros());
    drop(stage);
    // It is the system that keeps it.
    let mut stage = Stage::started(first(&[]));
    assert_ne!(stage.ask("launch.readAutostart"), Ok("off".into()));
    let off = Ok("off".into());
    assert_eq!(stage.ask(r#"launch.writeAutostart {"on":false}"#), off);
    assert_eq!(stage.ask(r#"launch.writeAutostart {"on":false}"#), off);
    assert_eq!(stage.ask("launch.readAutostart"), off);
}

pub fn system_opens_links() {
    let mut stage = Stage::started(first(&[]));
    stage.ask("launch.listen").expect("listen");
    let ours = Ok(serde_json::json!(["myntra-stage"]));
    assert_eq!(stage.ask("launch.registerSchemes"), ours);
    for number in 0..3 {
        run("open", &[&add(number)]);
        assert_eq!(next_link(&mut stage, Duration::from_secs(10)), add(number));
    }
    pid(&stage);
}

pub fn settings_open() {
    let is_open = || !run("pgrep", &["-x", "System Settings"]).is_empty();
    run("killall", &["System Settings"]);
    eventually("no settings", || !is_open());
    let mut stage = Stage::started(first(&[]));
    stage.ask("launch.openAutostartSettings").expect("open");
    eventually("the settings", is_open);
    run("killall", &["System Settings"]);
}

/// From another folder, and once more from the same one. Both would have the data of
/// the first.
pub fn copy_elsewhere() {
    let other = scratch("other").join("Stage Links.app");
    copy(&place().app, &other);
    let mut stage = Stage::started(first(&[]));
    let one = pid(&stage);
    stage.ask("launch.listen").expect("listen");
    let same = text(&place().app).to_owned();
    for (number, arguments) in [
        vec!["-n", "-a", text(&other)],
        vec!["-a", text(&other)],
        vec!["-n", "-a", &same],
    ]
    .into_iter()
    .enumerate()
    {
        let link = add(number);
        run("open", &[&arguments[..], &[&link]].concat());
        assert_eq!(next_link(&mut stage, Duration::from_secs(10)), link);
        eventually("only the first", || processes() == [one]);
        super::hide(&mut stage);
        run("open", &arguments);
        eventually("the window", || !crate::look::windows_of(one).is_empty());
        eventually("only the first", || processes() == [one]);
    }
    let _ = std::fs::remove_dir_all(other);
    register(&place().app);
}
