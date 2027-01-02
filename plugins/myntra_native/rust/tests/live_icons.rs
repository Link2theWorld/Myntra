#![allow(clippy::unwrap_used)]

mod support;

use std::collections::HashMap;
use std::fs;
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use myntra_native::api::icons::{AppIcon, AppIconKind, app_icon};
use myntra_native::base::background::spawn;
use myntra_native::base::main_thread::{When, post};

fn main() {
    support::live(&[
        ("real programs have an icon of their own", || {
            Box::pin(real_programs())
        }),
        ("the general icon and none", || Box::pin(general_and_none())),
        ("reading again gives the same", || Box::pin(same_again())),
        ("an update shows", || Box::pin(system::update_shows())),
        ("a busy main thread holds nothing up", || {
            Box::pin(busy_main_thread())
        }),
        ("how long it takes", || Box::pin(speed())),
        ("what only this system has", || Box::pin(system::special())),
    ]);
}

async fn find(program: &str, pixels: u32) -> AppIcon {
    match app_icon(program.to_owned(), None, pixels).await {
        Ok(icon) => icon,
        Err(failure) => panic!("{program}: {failure}"),
    }
}

/// Side, and the pixels with red first.
fn picture(icon: &AppIcon) -> (u32, Vec<u8>) {
    let file = icon.file.as_ref().expect("a file");
    let png = fs::read(file).unwrap();
    let mut decoder = png::Decoder::new(Cursor::new(png));
    decoder.set_transformations(
        png::Transformations::normalize_to_color8() | png::Transformations::ALPHA,
    );
    let mut reader = decoder.read_info().unwrap();
    let mut pixels = vec![0; reader.output_buffer_size().unwrap()];
    let frame = reader.next_frame(&mut pixels).unwrap();
    assert_eq!(frame.width, frame.height, "{file}");
    (frame.width, pixels)
}

/// To the eye. A Mac does not draw an icon the same to the last bit every time.
fn look_alike(one: &(u32, Vec<u8>), other: &(u32, Vec<u8>)) -> bool {
    let channels = one.1.len() / (one.0 * one.0) as usize;
    let seen = |(_, pixels): &(u32, Vec<u8>)| -> Vec<u32> {
        let pixels = pixels.chunks_exact(channels);
        pixels
            .flat_map(|pixel| {
                let alpha = u32::from(pixel[channels - 1]);
                let colours = pixel[..channels - 1].iter();
                colours
                    .map(move |&part| u32::from(part) * alpha / 255)
                    .chain([alpha])
            })
            .collect()
    };
    one.0 == other.0
        && one.1.len() == other.1.len()
        && seen(one)
            .iter()
            .zip(seen(other))
            .all(|(one, other)| one.abs_diff(other) <= 3)
}

/// How much of the side what can be seen takes.
fn visible_share((side, pixels): &(u32, Vec<u8>)) -> f64 {
    let side = *side as usize;
    let channels = pixels.len() / (side * side);
    let columns: Vec<_> = (0..side)
        .filter(|x| (0..side).any(|y| pixels[(y * side + x) * channels + channels - 1] > 127))
        .collect();
    match (columns.first(), columns.last()) {
        (Some(first), Some(last)) => (last - first + 1) as f64 / side as f64,
        _ => 0.0,
    }
}

/// For whoever looks at the pictures, in `ICONS_SEEN`.
fn keep(program: &str, icon: &AppIcon) {
    if let (Some(folder), Some(file)) = (std::env::var_os("ICONS_SEEN"), &icon.file) {
        let folder = PathBuf::from(folder);
        fs::create_dir_all(&folder).unwrap();
        let name = program.replace(['/', '\\', ':'], "_");
        fs::copy(file, folder.join(format!("{name}.png"))).unwrap();
    }
}

async fn real_programs() {
    let mut shares = Vec::new();
    for program in system::SURE {
        let icon = find(program, 104).await;
        assert_eq!(icon.kind, AppIconKind::Own, "{program}");
        let seen = picture(&icon);
        assert!(seen.0 >= 48, "{program} is {} wide", seen.0);
        assert!(visible_share(&seen) > 0.3, "{program} shows something");
    }
    let mut kinds = HashMap::new();
    for program in system::programs() {
        let icon = find(&program, 104).await;
        *kinds.entry(format!("{:?}", icon.kind)).or_insert(0) += 1;
        if icon.kind == AppIconKind::Own {
            shares.push(visible_share(&picture(&icon)));
            keep(&program, &icon);
        }
    }
    shares.sort_by(f64::total_cmp);
    println!(
        "  {kinds:?}; visible: {:.3} at least, {:.3} in the middle, {:.3} at most",
        shares[0],
        shares[shares.len() / 2],
        shares[shares.len() - 1]
    );
}

async fn general_and_none() {
    let general = find("", 104).await;
    assert_eq!(general.kind, AppIconKind::Generic);
    assert!(visible_share(&picture(&general)) > 0.3);
    keep("general", &general);
    for program in system::BARE {
        let icon = find(program, 104).await;
        assert_eq!(
            (icon.kind, icon.file),
            (AppIconKind::None, None),
            "{program}"
        );
    }
}

async fn same_again() {
    for program in system::SURE {
        let first = find(program, 64).await;
        let before = picture(&first);
        assert_eq!(find(program, 64).await, first);
        fs::remove_file(first.file.as_ref().unwrap()).unwrap();
        assert_eq!(find(program, 64).await, first);
        let after = picture(&first);
        assert!(
            look_alike(&before, &after),
            "{program} came out differently"
        );
    }
}

/// The interface is on the main thread, and it once had to lend a hand.
async fn busy_main_thread() {
    const BUSY: Duration = Duration::from_secs(5);
    let started = Instant::now();
    post(When::Promptly, || std::thread::sleep(BUSY)).unwrap();
    for program in system::SURE.iter().chain(&[""]) {
        find(program, 77).await;
    }
    let took = started.elapsed();
    println!("  {took:?} while the main thread slept for {BUSY:?}");
    assert!(took < BUSY);
}

async fn speed() {
    let programs: Vec<_> = system::programs();
    for pixels in [52, 105] {
        for what in ["new", "known"] {
            let mut took = Vec::new();
            let mut bytes = Vec::new();
            for program in &programs {
                let started = Instant::now();
                let icon = find(program, pixels).await;
                took.push(started.elapsed());
                bytes.extend(icon.file.map(|file| fs::metadata(file).unwrap().len()));
            }
            let usual = bytes.iter().sum::<u64>() / bytes.len() as u64;
            took.sort();
            let middle = took[took.len() / 2];
            println!(
                "  {pixels} {what}: {} programs, {:?} in all, {middle:?} in the middle, {:?} for \
                 95%, {:?} at most; {usual} bytes each",
                took.len(),
                took.iter().sum::<Duration>(),
                took[took.len() * 95 / 100],
                took[took.len() - 1],
            );
            assert!(what == "new" || middle < Duration::from_millis(1));
            assert!(usual < 30_000);
        }
    }
    let started = Instant::now();
    let asked: Vec<_> = programs
        .iter()
        .map(|program| spawn(app_icon(program.clone(), None, 131)))
        .collect();
    for asked in asked {
        asked.await.unwrap().unwrap();
    }
    println!("  all at once: {:?}", started.elapsed());
}

#[cfg(target_os = "macos")]
mod system {
    use super::*;
    use std::process::Command;
    use std::time::SystemTime;

    pub const SURE: &[&str] = &[
        "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
        "/System/Applications/Calculator.app/Contents/MacOS/Calculator",
        "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
        "/Applications/Safari.app/Contents/MacOS/Safari",
    ];
    pub const BARE: &[&str] = &["/usr/sbin/mDNSResponder", "/missing.app/Contents/MacOS/a"];

    pub fn programs() -> Vec<String> {
        [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
        ]
        .iter()
        .flat_map(|folder| fs::read_dir(folder).unwrap().flatten())
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|extension| extension == "app"))
        .map(|path| path.to_string_lossy().into_owned())
        .collect()
    }

    fn copy_all(from: &Path, to: &Path) {
        fs::create_dir_all(to).unwrap();
        for entry in fs::read_dir(from).unwrap().flatten() {
            let target = to.join(entry.file_name());
            if entry.file_type().unwrap().is_dir() {
                copy_all(&entry.path(), &target);
            } else {
                fs::copy(entry.path(), &target).unwrap();
            }
        }
    }

    pub async fn update_shows() {
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Some.app");
        copy_all(Path::new("/System/Applications/Calculator.app"), &app);
        let program = app.to_string_lossy().into_owned();
        let folder = fs::File::open(&app).unwrap();
        folder.set_modified(SystemTime::now()).unwrap();
        let before = find(&program, 104).await;
        // In place, so that the folder keeps its time, and the system its icon.
        fs::remove_dir_all(app.join("Contents/Resources")).unwrap();
        copy_all(
            Path::new("/System/Applications/Chess.app/Contents"),
            &app.join("Contents"),
        );
        let after = find(&program, 104).await;
        keep("before the update", &before);
        keep("after the update", &after);
        let chess = picture(&find("/System/Applications/Chess.app", 104).await);
        assert!(look_alike(&picture(&after), &chess));
        assert!(!look_alike(&picture(&before), &chess));
    }

    /// Somebody can have all icons dark, or in one colour. What is kept is the same for
    /// everybody, so that a change of that leaves nothing old behind.
    pub async fn special() {
        let set = |arguments: &[&str]| {
            let status = Command::new("/usr/bin/defaults").args(arguments).status();
            assert!(status.unwrap().success());
        };
        let mut seen = Vec::new();
        for (index, style) in ["RegularLight", "RegularDark", "TintedDark", "ClearLight"]
            .into_iter()
            .enumerate()
        {
            set(&["write", "-g", "AppleIconAppearanceTheme", style]);
            std::thread::sleep(Duration::from_secs(2));
            let app = "/System/Applications/Calculator.app";
            let icon = find(app, 104).await;
            fs::remove_file(icon.file.as_ref().unwrap()).unwrap();
            let icon = find(app, 104).await;
            keep(&format!("Calculator {index} {style}"), &icon);
            seen.push(picture(&icon));
        }
        set(&["delete", "-g", "AppleIconAppearanceTheme"]);
        assert!(seen.iter().all(|picture| look_alike(picture, &seen[0])));
    }
}

#[cfg(windows)]
mod system {
    use super::*;

    pub const SURE: &[&str] = &[
        r"C:\Windows\explorer.exe",
        r"C:\Windows\regedit.exe",
        r"C:\Windows\System32\cmd.exe",
        r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    ];
    pub const BARE: &[&str] = &[
        r"C:\Windows\System32\where.exe",
        r"C:\missing.exe",
        "System",
    ];

    fn walk(folder: &Path, deeper: u32, found: &mut Vec<String>) {
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|extension| extension == "exe") {
                found.push(path.to_string_lossy().into_owned());
            } else if deeper > 0 && entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                walk(&path, deeper - 1, found);
            }
        }
    }

    pub fn programs() -> Vec<String> {
        let mut found = Vec::new();
        for folder in [
            r"C:\Windows",
            r"C:\Program Files",
            r"C:\Program Files (x86)",
        ] {
            walk(
                Path::new(folder),
                u32::from(folder != r"C:\Windows") * 3,
                &mut found,
            );
        }
        walk(Path::new(r"C:\Windows\SystemApps"), 1, &mut found);
        found.retain(|program| !program.contains(r"\Windows Kits\"));
        found.truncate(400);
        found
    }

    pub async fn update_shows() {
        let dir = tempfile::tempdir().unwrap();
        let program = dir.path().join("some.exe");
        fs::copy(SURE[0], &program).unwrap();
        let program = program.to_string_lossy().into_owned();
        let before = find(&program, 104).await;
        fs::copy(SURE[3], &program).unwrap();
        let after = find(&program, 104).await;
        assert_ne!(after.file, before.file);
        assert!(!look_alike(&picture(&after), &picture(&before)));
    }

    /// The picture of the package and not the icon in the program, which most have none.
    pub async fn special() {
        let mut count = 0;
        for shelf in [r"C:\Program Files\WindowsApps", r"C:\Windows\SystemApps"] {
            for package in fs::read_dir(shelf).into_iter().flatten().flatten() {
                let Ok(manifest) = fs::read_to_string(package.path().join("AppxManifest.xml"))
                else {
                    continue;
                };
                for part in manifest.split("Executable=\"").skip(1) {
                    let inside = part.split('"').next().unwrap();
                    let program = package.path().join(inside);
                    if !program.is_file() {
                        continue;
                    }
                    let program = program.to_string_lossy().into_owned();
                    let icon = find(&program, 104).await;
                    println!("  {:?} {program}", icon.kind);
                    keep(&program, &icon);
                    count += i32::from(icon.kind == AppIconKind::Own);
                }
            }
        }
        println!("  {count} programs out of packages");
        assert!(count > 0);
    }
}

#[cfg(target_os = "linux")]
mod system {
    use super::*;
    use std::env;
    use std::ffi::CString;
    use std::process::{Child, Command};

    use myntra_native::base::main_thread::call;

    /// The browsers as their processes are called, which no entry says.
    pub const SURE: &[&str] = &[
        "/usr/bin/gnome-calculator",
        "/usr/bin/nautilus",
        "/opt/google/chrome/chrome",
        "/opt/microsoft/msedge/msedge",
        "/usr/lib/firefox/firefox",
    ];
    pub const BARE: &[&str] = &["/usr/bin/python3", "/usr/bin/true", "/missing"];

    /// Longer than what is known of the desktop is used.
    const NOTICED_AFTER: Duration = Duration::from_secs(31);

    pub fn programs() -> Vec<String> {
        let mut programs: Vec<_> = entries()
            .iter()
            .filter_map(|(_, program)| program.clone())
            .collect();
        programs.sort();
        programs.dedup();
        programs
    }

    /// Icon and program of every entry, read in another way than the library does.
    fn entries() -> Vec<(String, Option<String>)> {
        let value = |text: &str, key: &str| {
            let line = text.lines().find(|line| line.starts_with(key))?;
            Some(line[key.len()..].trim().to_owned())
        };
        fs::read_dir("/usr/share/applications")
            .unwrap()
            .flatten()
            .filter_map(|entry| fs::read_to_string(entry.path()).ok())
            .filter_map(|text| Some((value(&text, "Icon=")?, value(&text, "Exec=")?)))
            .map(|(icon, exec)| {
                let word = exec.split(' ').next().unwrap().trim_matches('"');
                let output = Command::new("which").arg(word).output().unwrap();
                let found = String::from_utf8(output.stdout).unwrap();
                let program = fs::canonicalize(found.trim()).ok();
                (
                    icon,
                    program.map(|path| path.to_string_lossy().into_owned()),
                )
            })
            .collect()
    }

    /// In the folders of the user, as somebody who installs a program for himself.
    fn share() -> PathBuf {
        Path::new(&env::var_os("HOME").unwrap()).join(".local/share")
    }

    fn put_entry(name: &str, icon: &str) -> (PathBuf, String) {
        let entry = share().join(format!("applications/{name}.desktop"));
        let program = format!("/opt/{name}/{name}");
        fs::create_dir_all(entry.parent().unwrap()).unwrap();
        let text = format!("[Desktop Entry]\nExec={program} %U\nIcon={icon}\n");
        fs::write(&entry, text).unwrap();
        (entry, program)
    }

    pub async fn update_shows() {
        assert_eq!(
            find("/opt/myntra-check/myntra-check", 64).await.kind,
            AppIconKind::None
        );
        let (entry, program) = put_entry("myntra-check", "myntra-check");
        let program = program.as_str();
        let png = share().join("icons/hicolor/64x64/apps/myntra-check.png");
        fs::create_dir_all(png.parent().unwrap()).unwrap();
        fs::copy(find(SURE[0], 64).await.file.unwrap(), &png).unwrap();
        tokio::time::sleep(NOTICED_AFTER).await;
        let before = find(program, 64).await;
        assert_eq!(before.kind, AppIconKind::Own);
        fs::copy(find(SURE[1], 64).await.file.unwrap(), &png).unwrap();
        let after = find(program, 64).await;
        fs::remove_file(entry).unwrap();
        fs::remove_file(png).unwrap();
        assert_ne!(after.file, before.file);
        assert!(!look_alike(&picture(&after), &picture(&before)));
    }

    pub async fn special() {
        another_theme().await;
        gtk_agrees().await;
        only_in_gtk().await;
        flatpak().await;
    }

    async fn another_theme() {
        let set = |theme: &str| {
            let status = Command::new("gsettings")
                .args(["set", "org.gnome.desktop.interface", "icon-theme", theme])
                .status();
            assert!(status.unwrap().success());
        };
        let before = find("", 104).await;
        set("breeze");
        tokio::time::sleep(NOTICED_AFTER).await;
        let after = find("", 104).await;
        set("Adwaita");
        keep("general in breeze", &after);
        assert!(!look_alike(&picture(&after), &picture(&before)));
    }

    /// Whatever GTK finds an icon for has one here, without asking GTK.
    async fn gtk_agrees() {
        if env::var_os("DISPLAY").is_none() {
            return;
        }
        let mut count = 0;
        for (icon, program) in entries() {
            let Some(program) = program else { continue };
            let name = CString::new(icon.clone()).unwrap();
            let is_known = call(When::Promptly, move || {
                // SAFETY: this is the main thread, and the name outlives the call.
                Ok(unsafe {
                    gtk_sys::gtk_init_check(std::ptr::null_mut(), std::ptr::null_mut()) != 0
                        && gtk_sys::gtk_icon_theme_has_icon(
                            gtk_sys::gtk_icon_theme_get_default(),
                            name.as_ptr(),
                        ) != 0
                })
            });
            if !is_known.await.unwrap() {
                println!("  GTK has no {icon} for {program}");
                continue;
            }
            let found = find(&program, 104).await;
            let is_launcher = ["python", "perl", "bash", "dash", "gjs"]
                .iter()
                .any(|name| program.contains(name));
            let expected = match icon.as_str() {
                "application-x-executable" => AppIconKind::Generic,
                _ => AppIconKind::Own,
            };
            assert!(
                is_launcher || found.kind == expected,
                "{program} should have {icon}"
            );
            count += 1;
        }
        println!("  GTK and we agree about {count} programs");
        assert!(count > 3);
    }

    /// Themes have this one only as an outline, and GTK has it in itself.
    async fn only_in_gtk() {
        if env::var_os("DISPLAY").is_none() {
            return;
        }
        let (entry, program) = put_entry("myntra-built-in", "format-text-underline");
        tokio::time::sleep(NOTICED_AFTER).await;
        let icon = find(&program, 48).await;
        fs::remove_file(entry).unwrap();
        assert_eq!(icon.kind, AppIconKind::Own);
        assert!(visible_share(&picture(&icon)) > 0.3);
        keep("only in GTK", &icon);
    }

    /// Made the way Flatpak does it, with the same tool.
    async fn flatpak() {
        struct Ended(Child);
        impl Drop for Ended {
            fn drop(&mut self) {
                let _ = self.0.kill();
                let _ = self.0.wait();
            }
        }
        let dir = tempfile::tempdir().unwrap();
        let info = dir.path().join("info");
        fs::write(&info, "[Application]\nname=org.gnome.Calculator\n").unwrap();
        let sandbox = Command::new("bwrap")
            .args(["--ro-bind", "/usr", "/usr", "--symlink", "usr/lib", "/lib"])
            .args(["--symlink", "usr/lib64", "/lib64"])
            .args(["--proc", "/proc", "--dev", "/dev"])
            .args(["--ro-bind", "/usr/bin/perl", "/app/bin/some-program"])
            .arg("--ro-bind")
            .arg(&info)
            .args(["/.flatpak-info", "/app/bin/some-program", "-e", "sleep 60"])
            .spawn();
        let sandbox = Ended(sandbox.unwrap());
        tokio::time::sleep(Duration::from_secs(1)).await;
        let children = format!("/proc/{0}/task/{0}/children", sandbox.0.id());
        let pid = fs::read_to_string(children).unwrap();
        let pid = pid
            .split_whitespace()
            .next()
            .map(|pid| pid.parse().unwrap());
        for pid in [pid, None] {
            let program = "/app/bin/some-program".to_owned();
            let icon = app_icon(program, pid, 104).await.unwrap();
            assert_eq!(icon, find(SURE[0], 104).await, "{pid:?}");
        }
    }
}
