use std::fs;
use std::path::Path;

use serde_json::{Value, json};

use crate::Check;
use crate::stage::Stage;

pub const CHECKS: &[Check] = &[
    (
        "an icon is a file that gives nothing away",
        file_tells_nothing,
    ),
    ("what has no icon says so", none_says_so),
    ("a page of icons leaves the interface alone", page_of_icons),
];

#[cfg(target_os = "macos")]
const KNOWN: &str = "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder";
#[cfg(windows)]
const KNOWN: &str = r"C:\Windows\explorer.exe";
#[cfg(target_os = "linux")]
const KNOWN: &str = "/usr/bin/gnome-calculator";

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR";

fn find(stage: &mut Stage, program: &str) -> Value {
    let order = format!(
        "icons.find {}",
        json!({ "program": program, "pixels": 104 })
    );
    stage.ask(&order).expect("the icon")
}

fn file_tells_nothing() {
    let mut stage = Stage::open(&[]);
    let icon = find(&mut stage, KNOWN);
    println!("  {icon}");
    assert_eq!(icon["kind"], "own");
    let file = Path::new(icon["file"].as_str().expect("a file"));
    let png = fs::read(file).expect("a file that is there");
    assert!(png.starts_with(PNG) && png.ends_with(b"IEND\xaeB`\x82"));
    assert_eq!(png[16..20], png[20..24], "it is square");
    let name = file.file_stem().expect("a name").to_string_lossy();
    assert!(
        name.bytes()
            .all(|byte| byte == b'-' || byte.is_ascii_hexdigit())
    );
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let others = |path: &Path| {
            let mode = fs::metadata(path)
                .expect("it is there")
                .permissions()
                .mode();
            mode & 0o077
        };
        assert_eq!(others(file), 0);
        assert_eq!(others(file.parent().expect("a folder")), 0);
    }
}

fn none_says_so() {
    let mut stage = Stage::open(&[]);
    let general = find(&mut stage, "");
    println!("  {general}");
    assert_eq!(general["kind"], "generic");
    assert!(Path::new(general["file"].as_str().expect("a file")).is_file());
    let none = find(&mut stage, "/missing/program");
    assert_eq!(none, json!({ "kind": "none", "file": null }));
}

fn page_of_icons() {
    let mut stage = Stage::open(&[]);
    let programs = programs();
    let mut shortest = f64::MAX;
    for pixels in [41, 82, 123] {
        let order = json!({ "programs": programs, "pixels": pixels });
        for _ in 0..2 {
            let seen = stage
                .ask(&format!("icons.many {order}"))
                .expect("the icons");
            println!("  {} at {pixels}: {seen}", programs.len());
            assert!(seen["kinds"]["own"].as_u64() > Some(0));
            shortest = shortest.min(seen["pause"].as_f64().expect("a number"));
        }
    }
    // Another program can take the processor for a while, but not every time.
    assert!(shortest < 50.0);
}

#[cfg(target_os = "macos")]
fn programs() -> Vec<String> {
    below("/System/Applications", ".app")
}

#[cfg(windows)]
fn programs() -> Vec<String> {
    let mut programs = below(r"C:\Windows\System32", ".exe");
    programs.truncate(150);
    programs.push(KNOWN.to_owned());
    programs
}

/// Most of them are no programs that a desktop knows, which has to be found out first.
#[cfg(target_os = "linux")]
fn programs() -> Vec<String> {
    let mut programs = below("/usr/bin", "");
    programs.truncate(150);
    programs.push(KNOWN.to_owned());
    programs
}

fn below(folder: &str, ending: &str) -> Vec<String> {
    fs::read_dir(folder)
        .expect("the folder")
        .flatten()
        .map(|entry| entry.path().to_string_lossy().into_owned())
        .filter(|path| path.ends_with(ending))
        .collect()
}
