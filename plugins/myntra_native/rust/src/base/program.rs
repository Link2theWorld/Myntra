//! The file this program was started from, for starting it once more.

use std::ffi::OsString;
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use super::Failure;

const DELETED: &[u8] = b" (deleted)";

pub struct Program {
    pub path: PathBuf,
    pub is_app_image: bool,
}

/// Asked for once: after an update has replaced the file, Linux says it is deleted.
pub fn program() -> Result<&'static Program, Failure> {
    static PROGRAM: OnceLock<Result<Program, Failure>> = OnceLock::new();
    PROGRAM
        .get_or_init(|| {
            let running = std::env::current_exe()
                .map_err(|error| Failure::from_io("base.no-program", &error))?;
            let running = still_there(running);
            let app_image = app_image(&running);
            let is_app_image = app_image.is_some();
            let path = app_image.unwrap_or(running);
            Ok(Program { path, is_app_image })
        })
        .as_ref()
        .map_err(Clone::clone)
}

/// An AppImage runs from a folder that is another one every time, and only the file
/// itself can be started again. Programs it starts inherit the variables, so they
/// count only for what is in that folder.
fn app_image(running: &Path) -> Option<PathBuf> {
    let variable = |name| std::env::var_os(name).map(PathBuf::from);
    let folder = variable("APPDIR")?;
    let image = variable("APPIMAGE")?;
    (image.is_absolute() && running.starts_with(folder)).then_some(image)
}

fn still_there(running: PathBuf) -> PathBuf {
    match running.as_os_str().as_bytes().strip_suffix(DELETED) {
        Some(before) if !running.exists() => OsString::from_vec(before.to_vec()).into(),
        _ => running,
    }
}

#[cfg(test)]
mod tests {
    use std::process::{Command, Stdio};

    use super::*;

    #[test]
    fn a_program_that_an_update_replaced_is_started_by_the_path_it_had() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("sh");
        // A process that has just been started could still hold a file written here open.
        let install = || {
            let copy = Command::new("cp").arg("/bin/sh").arg(&path).status();
            assert!(copy.unwrap().success());
        };
        let runs = |program: &Path| Command::new(program).args(["-c", "true"]).status();
        install();
        // It waits for what it is to do.
        let mut old = Command::new(&path).stdin(Stdio::piped()).spawn().unwrap();
        std::fs::remove_file(&path).unwrap();
        install();
        let seen = std::fs::read_link(format!("/proc/{}/exe", old.id())).unwrap();
        old.kill().unwrap();
        old.wait().unwrap();
        assert!(runs(&seen).is_err(), "{seen:?}");
        let found = still_there(seen);
        assert_eq!(found, path);
        assert!(runs(&found).unwrap().success());
    }

    #[test]
    fn a_program_that_is_there_keeps_its_name_whatever_it_is() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("myntra (deleted)");
        std::fs::write(&path, "").unwrap();
        assert_eq!(still_there(path.clone()), path);
    }
}
