use std::ffi::OsStr;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::thread::{JoinHandle, sleep};
use std::time::Duration;

use super::{ODD, add, copy_of, ended, next_link, output_of, scratch, start_again};
use crate::look::windows_of;
use crate::stage::{Stage, command};

const SCHEME: &str = "x-scheme-handler/myntra-stage";
const ENTRY: &str = ".config/autostart/Myntra Stage.desktop";
const LINKS: &str = "applications/myntra-stage-url-handler.desktop";
/// In milliseconds.
pub const QUICK: u128 = 300;

pub fn first(links: &[&str]) -> Command {
    command(links)
}

pub fn again(link: Option<&str>) -> Command {
    command(link.as_slice())
}

pub fn pid(stage: &Stage) -> u32 {
    stage.pid()
}

/// GNOME and KDE leave that to the token, which a start from a terminal has none of.
pub fn assert_in_front(_pid: u32) {}

pub fn with_the_keyboard<T>(work: impl FnOnce() -> T) -> T {
    work()
}

pub fn garbled() -> Option<Command> {
    let mut command = command(&[]);
    command.arg(OsStr::from_bytes(b"myntra-stage://add?secret=\xff\xfe"));
    Some(command)
}

fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").expect("a home"))
}

fn data() -> PathBuf {
    std::env::var_os("XDG_DATA_HOME").map_or_else(|| home().join(".local/share"), PathBuf::from)
}

fn run(program: &str, arguments: &[&str]) -> String {
    let mut command = Command::new(program);
    command.args(arguments);
    output_of(command)
}

/// Stands in for an AppImage: one file that runs what is in another folder.
fn app_image(program: &Path) -> PathBuf {
    let image = scratch("image").join(ODD).join("Myntra Stage.AppImage");
    std::fs::create_dir_all(image.parent().expect("a folder")).expect("a folder");
    let folder = program.parent().expect("a folder");
    let quoted = |path: &Path| format!("'{}'", path.display());
    let script = format!(
        "#!/bin/sh\nexport APPDIR={} APPIMAGE={}\nexec {} \"$@\"\n",
        quoted(folder),
        quoted(&image),
        quoted(program)
    );
    std::fs::write(&image, script).expect("the image");
    std::fs::set_permissions(&image, std::fs::Permissions::from_mode(0o755)).expect("its mode");
    image
}

fn program() -> PathBuf {
    std::fs::canonicalize(std::env::var_os("STAGE_APP").expect("STAGE_APP")).expect("the stage")
}

/// As `gio launch` does it, but it leaves the input alone.
const LAUNCH: &str = r#"
import sys
from gi.repository import GLib, GioUnix
entry = GioUnix.DesktopAppInfo.new_from_filename(sys.argv[1])
entry.launch_uris_as_manager(
    [], None, GLib.SpawnFlags.CHILD_INHERITS_STDIN, None, None, None, None)
"#;

/// The desktop starts what the entry says, from a path full of traps, and then from the
/// one file of an AppImage.
pub fn entry_works() {
    let entry = home().join(ENTRY);
    let copy = copy_of(&program());
    for program in [copy.clone(), app_image(&copy)] {
        let mut stage = Stage::started(Command::new(&program));
        let written = stage.ask(r#"launch.writeAutostart {"on":true}"#);
        assert_eq!(written, Ok("on".into()));
        drop(stage);
        let file = std::fs::read_to_string(&entry).expect("the entry");
        println!("  {}", file.replace('\n', " | "));
        assert!(file.contains(&format!("\nTryExec={}\n", program.display())));
        println!("  systemd makes of it {}", unit_of(&entry));

        let mut start = Command::new("python3");
        start.args(["-c", LAUNCH]).arg(&entry);
        let mut stage = Stage::started(start);
        assert_eq!(stage.ask("launch.startedAtLogin"), Ok(true.into()));
        assert_eq!(stage.ask("launch.readAutostart"), Ok("on".into()));
        let written = stage.ask(r#"launch.writeAutostart {"on":false}"#);
        assert_eq!(written, Ok("off".into()));
        assert!(!entry.exists());
        assert!(stage.ask("launch.openAutostartSettings").is_err());
        // No child of ours that would end with its stage.
        stage.tell("quit");
        sleep(Duration::from_secs(1));
    }
}

/// GNOME and KDE leave the start to systemd, which reads the file in its own way.
fn unit_of(entry: &Path) -> String {
    let out = scratch("units");
    let generator = "/usr/lib/systemd/user-generators/systemd-xdg-autostart-generator";
    if !Path::new(generator).exists() {
        return "nothing: it is not here".to_owned();
    }
    let out_name = out.to_str().expect("a name");
    let mut command = Command::new(generator);
    command
        .args([out_name, out_name, out_name])
        .env("XDG_CONFIG_HOME", home().join(".config"));
    output_of(command);
    let unit = run("sh", &["-c", &format!("cat '{out_name}'/app-*.service")]);
    let start = unit
        .lines()
        .find(|line| line.starts_with("ExecStart=") && line.contains("yntra"))
        .unwrap_or_else(|| panic!("no unit for {}: {unit}", entry.display()));
    assert!(start.contains("--started-at-login"), "{start}");
    assert!(start.contains("50%"), "{start}");
    start.to_owned()
}

fn handler() -> String {
    run("xdg-mime", &["query", "default", SCHEME])
}

/// Leaves the links to nobody.
fn forget_links() {
    let _ = std::fs::remove_file(data().join(LINKS));
    let _ = std::fs::remove_file(home().join(".config/mimeapps.list"));
}

pub fn system_opens_links() {
    forget_links();
    let image = app_image(&copy_of(&program()));
    let mut stage = Stage::started(Command::new(&image));
    stage.ask("launch.listen").expect("listen");
    let ours = serde_json::json!(["myntra-stage"]);
    assert_eq!(stage.ask("launch.registerSchemes"), Ok(ours.clone()));
    assert_eq!(handler(), "myntra-stage-url-handler.desktop");
    let file = data().join(LINKS);
    let written = || std::fs::metadata(&file).expect("the file").modified().ok();
    let before = written();
    assert_eq!(stage.ask("launch.registerSchemes"), Ok(ours));
    assert_eq!(written(), before, "nothing had to be written");

    for number in 0..3 {
        run("gio", &["open", &add(number)]);
        assert_eq!(next_link(&mut stage, Duration::from_secs(10)), add(number));
    }

    // Whoever has the links keeps them.
    let other = data().join("applications/other.desktop");
    let text = format!(
        "[Desktop Entry]\nType=Application\nName=O\nExec=/usr/bin/true %u\nMimeType={SCHEME};\n"
    );
    std::fs::write(&other, text).expect("another program");
    run("xdg-mime", &["default", "other.desktop", SCHEME]);
    assert_eq!(handler(), "other.desktop");
    sleep(Duration::from_secs(1));
    let nothing = Ok(serde_json::json!([]));
    assert_eq!(stage.ask("launch.registerSchemes"), nothing);
    assert_eq!(handler(), "other.desktop");
    let _ = std::fs::remove_file(other);
    forget_links();
}

/// As after a package: the file for the links is there for everybody, and the one an
/// AppImage left with the user only stands in its way.
pub fn packaged() {
    forget_links();
    let share = scratch("share");
    let folder = share.join("applications");
    std::fs::create_dir_all(&folder).expect("a folder");
    let name = "io.github.link2theworld.myntra.stage.desktop";
    let text = format!(
        "[Desktop Entry]\nType=Application\nName=S\nExec={} %u\nMimeType={SCHEME};\n",
        program().display()
    );
    std::fs::write(folder.join(name), text).expect("the file");
    run(
        "update-desktop-database",
        &[folder.to_str().expect("a name")],
    );
    let own = data().join(LINKS);
    std::fs::create_dir_all(own.parent().expect("a folder")).expect("a folder");
    std::fs::write(&own, "[Desktop Entry]\nType=Application\n").expect("the older file");

    let mut start = command(&[]);
    start.env("XDG_DATA_DIRS", format!("{}:/usr/share", share.display()));
    let mut stage = Stage::started(start);
    let ours = Ok(serde_json::json!(["myntra-stage"]));
    assert_eq!(stage.ask("launch.registerSchemes"), ours);
    assert!(!own.exists());
    drop(stage);

    // Without a package and outside an AppImage nothing is written.
    let mut stage = Stage::open(&[]);
    let nothing = Ok(serde_json::json!([]));
    assert_eq!(stage.ask("launch.registerSchemes"), nothing);
    assert!(!own.exists());
}

/// What is left with the user once the program is gone does nothing any more.
pub fn gone() {
    forget_links();
    let image = app_image(&copy_of(&program()));
    let mut stage = Stage::started(Command::new(&image));
    stage
        .ask(r#"launch.writeAutostart {"on":true}"#)
        .expect("the entry");
    stage.ask("launch.registerSchemes").expect("the links");
    drop(stage);
    std::fs::remove_file(&image).expect("gone");
    let entry = home().join(ENTRY);
    assert!(entry.exists() && data().join(LINKS).exists());
    for file in [entry.clone(), data().join(LINKS)] {
        let started = Command::new("gio")
            .arg("launch")
            .arg(&file)
            .stderr(Stdio::null())
            .status()
            .expect("gio");
        assert!(!started.success(), "{} still starts", file.display());
    }
    let opener = run("gio", &["mime", SCHEME]);
    assert!(!opener.contains("Default application for"), "{opener}");
    let _ = std::fs::remove_file(entry);
    forget_links();
}

/// Like every version so far, an application that takes the command line of whoever
/// comes later. It is still open when a newer one is installed over it.
const OLDER: &str = r#"
import sys
from gi.repository import Gio
def came(app, line):
    print(*line.get_arguments()[1:], flush=True)
    return 0
app = Gio.Application(application_id="io.github.link2theworld.myntra.stage",
                      flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
app.connect("command-line", came)
app.hold()
app.run(["older", "ready"])
"#;

pub fn older_version() {
    let mut older = Command::new("python3")
        .args(["-c", OLDER])
        .stdout(Stdio::piped())
        .spawn()
        .expect("python");
    let lines = lines_of(&mut older);
    let next = || lines.recv_timeout(Duration::from_secs(10)).expect("a line");
    assert_eq!(next(), "ready");
    let newer = start_again(Some(&add(1)));
    let pid = newer.id();
    ended(newer);
    assert_eq!(next(), add(1));
    assert!(windows_of(pid).is_empty());
    let _ = older.kill();
    let _ = older.wait();
}

fn lines_of(program: &mut Child) -> Receiver<String> {
    use std::io::{BufRead, BufReader};
    let output = program.stdout.take().expect("a way out");
    let (sender, lines) = channel();
    std::thread::spawn(move || {
        for line in BufReader::new(output).lines().map_while(Result::ok) {
            if sender.send(line).is_err() {
                break;
            }
        }
    });
    lines
}

/// Takes the place of the one of the desktop, and writes down what it is to select.
pub struct FileManager {
    shown: Receiver<Vec<String>>,
    stop: tokio::sync::oneshot::Sender<()>,
    playing: JoinHandle<()>,
}

struct Shown(Sender<Vec<String>>);

#[zbus::interface(name = "org.freedesktop.FileManager1")]
impl Shown {
    fn show_items(&self, addresses: Vec<String>, _startup_id: String) {
        let _ = self.0.send(addresses);
    }
}

pub fn file_manager() -> FileManager {
    let (sender, shown) = channel();
    let (stop, stopped) = tokio::sync::oneshot::channel();
    let (ready, is_ready) = channel();
    let playing = std::thread::spawn(move || {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("a runtime");
        runtime.block_on(async {
            let name = "org.freedesktop.FileManager1";
            let _connection = zbus::connection::Builder::session()
                .name(name)
                .serve_at("/org/freedesktop/FileManager1", Shown(sender))
                .build()
                .await
                .expect("the session bus");
            ready.send(()).expect("somebody waits");
            let _ = stopped.await;
        });
    });
    is_ready
        .recv_timeout(Duration::from_secs(10))
        .expect("the file manager is there");
    FileManager {
        shown,
        stop,
        playing,
    }
}

pub fn assert_selected(manager: &FileManager, file: &Path) {
    let shown = manager
        .shown
        .recv_timeout(Duration::from_secs(5))
        .expect("somebody was asked");
    println!("  {shown:?}");
    let back = run(
        "python3",
        &[
            "-c",
            "import sys,urllib.parse as u; print(u.unquote(u.urlparse(sys.argv[1]).path))",
            &shown[0],
        ],
    );
    assert_eq!((shown.len(), Path::new(&back)), (1, file));
}

pub fn close(manager: FileManager) {
    let _ = manager.stop.send(());
    let _ = manager.playing.join();
}
