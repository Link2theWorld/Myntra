mod schemes;

use std::io;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use super::autostart::Entry;
use super::desktop_file;
use crate::base::program::program;
use crate::base::{Failure, FailureKind, background, bus, edition, files};

pub use schemes::register_schemes;

fn program_path() -> Result<&'static str, Failure> {
    let path = &program()?.path;
    path.to_str()
        .ok_or_else(|| Failure::new(FailureKind::Invalid, "launch.program-name"))
}

/// Not what `XDG_CONFIG_HOME` says: the older versions have theirs here.
fn entry_path() -> Result<PathBuf, Failure> {
    let name = edition::chosen()?.display_name;
    Ok(edition::home()?
        .join(".config/autostart")
        .join(format!("{name}.desktop")))
}

/// None when there is no such file.
fn read(path: &Path, code: &'static str) -> Result<Option<String>, Failure> {
    match std::fs::read(path) {
        Ok(content) => Ok(Some(String::from_utf8_lossy(&content).into_owned())),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(Failure::from_io(code, &error)),
    }
}

fn write(path: &Path, content: &str, code: &'static str) -> Result<(), Failure> {
    let folder = path.parent().unwrap_or(Path::new("/"));
    std::fs::create_dir_all(folder)
        .and_then(|()| files::replace(path, content.as_bytes()))
        .map_err(|error| Failure::from_io(code, &error))
}

fn remove(path: &Path, code: &'static str) -> Result<(), Failure> {
    match std::fs::remove_file(path) {
        Err(error) if error.kind() != io::ErrorKind::NotFound => {
            Err(Failure::from_io(code, &error))
        }
        _ => Ok(()),
    }
}

fn wanted_entry() -> Result<String, Failure> {
    Ok(desktop_file::at_login(edition::chosen()?, program_path()?))
}

pub fn entry() -> Result<Entry, Failure> {
    let Some(file) = read(&entry_path()?, "launch.autostart")? else {
        return Ok(Entry::Absent);
    };
    Ok(if desktop_file::is_turned_off(&file) {
        Entry::TurnedOff
    } else if desktop_file::starts_the_same(&file, &wanted_entry()?) {
        Entry::Current
    } else {
        Entry::Outdated
    })
}

pub fn write_entry(enabled: bool) -> Result<(), Failure> {
    let path = entry_path()?;
    if enabled {
        write(&path, &wanted_entry()?, "launch.autostart")
    } else {
        remove(&path, "launch.autostart")
    }
}

/// The desktops have no common place for it, and what was turned off there can be
/// turned on again in Myntra.
pub async fn open_autostart_settings() -> Result<(), Failure> {
    Err(Failure::unsupported("launch.no-settings"))
}

/// A program of the system, which must not find the libraries of an AppImage.
fn outside(name: &str) -> Command {
    let mut command = Command::new(name);
    if program().is_ok_and(|program| program.is_app_image) {
        command.env_remove("LD_LIBRARY_PATH");
    }
    command.stdin(Stdio::null()).stdout(Stdio::null());
    command
}

pub async fn reveal(path: String) -> Result<(), Failure> {
    let Err(failure) = select(&path).await else {
        return Ok(());
    };
    log::info!("no file manager to select a file in, so its folder opens: {failure}");
    background::blocking(move || {
        let folder = Path::new(&path).parent().unwrap_or(Path::new("/"));
        let status = outside("xdg-open")
            .arg(folder)
            .status()
            .map_err(|error| Failure::from_io("launch.reveal", &error))?;
        if status.success() {
            Ok(())
        } else {
            Err(Failure::new(FailureKind::Other, "launch.reveal")
                .with_os_code(status.code().unwrap_or_default()))
        }
    })
    .await
}

async fn select(path: &str) -> Result<(), Failure> {
    let failed = |error| Failure::new(FailureKind::Other, "launch.reveal").with_detail(error);
    let connection = bus::session().await?;
    connection
        .call_method(
            Some("org.freedesktop.FileManager1"),
            "/org/freedesktop/FileManager1",
            Some("org.freedesktop.FileManager1"),
            "ShowItems",
            &(vec![file_address(path)], ""),
        )
        .await
        .map(|_| ())
        .map_err(failed)
}

fn file_address(path: &str) -> String {
    let path: String = path
        .bytes()
        .map(|byte| match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' | b'/' => {
                char::from(byte).to_string()
            }
            _ => format!("%{byte:02X}"),
        })
        .collect();
    format!("file://{path}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_address_of_a_file_keeps_every_character() {
        assert_eq!(
            file_address("/home/u/我 50%.txt"),
            "file:///home/u/%E6%88%91%2050%25.txt"
        );
    }

    #[test]
    fn removing_what_is_not_there_succeeds() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("below/it.desktop");
        assert!(read(&path, "test").unwrap().is_none());
        remove(&path, "test").unwrap();
        write(&path, "one", "test").unwrap();
        assert_eq!(read(&path, "test").unwrap().unwrap(), "one");
        remove(&path, "test").unwrap();
        assert!(!path.exists());
        assert_eq!(
            write(Path::new("/proc/none/it"), "", "test")
                .unwrap_err()
                .code,
            "test"
        );
    }
}
