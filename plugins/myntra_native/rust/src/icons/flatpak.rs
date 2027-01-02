use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use super::keyfile::value;

const APP: &str = "/app/";

/// Which Flatpak app a running program belongs to. Each of them is `/app/…` to itself
/// and to whoever looks from outside, and only the process knows which one it is.
pub struct Flatpaks {
    processes: PathBuf,
    /// All that run, looked through at most once.
    apps: OnceLock<HashMap<String, String>>,
}

impl Flatpaks {
    /// `processes` is `/proc`.
    pub fn new(processes: PathBuf) -> Self {
        Self {
            processes,
            apps: OnceLock::new(),
        }
    }

    pub fn app_of(&self, program: &str, pid: Option<u32>) -> Option<String> {
        if !program.starts_with(APP) {
            return None;
        }
        if let Some(pid) = pid {
            let process = self.processes.join(pid.to_string());
            // The number may have gone to another program by now.
            if program_of(&process).as_deref() == Some(program) {
                return app_in(&process);
            }
        }
        self.apps
            .get_or_init(|| {
                fs::read_dir(&self.processes)
                    .into_iter()
                    .flatten()
                    .flatten()
                    .filter_map(|process| {
                        let process = process.path();
                        let program = program_of(&process)?;
                        let app = program.starts_with(APP).then(|| app_in(&process))??;
                        Some((program, app))
                    })
                    .collect()
            })
            .get(program)
            .cloned()
    }
}

/// An updated program goes on running from a file that is no longer there.
pub fn without_mark(program: &str) -> &str {
    program.strip_suffix(" (deleted)").unwrap_or(program)
}

fn program_of(process: &Path) -> Option<String> {
    let program = fs::read_link(process.join("exe")).ok()?;
    Some(without_mark(program.to_str()?).to_owned())
}

fn app_in(process: &Path) -> Option<String> {
    let info = fs::read_to_string(process.join("root/.flatpak-info")).ok()?;
    value(&info, "Application", "name").map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    struct Processes {
        dir: tempfile::TempDir,
    }

    impl Processes {
        fn start(&self, pid: u32, program: &str, app: Option<&str>) {
            let process = self.dir.path().join(pid.to_string());
            fs::create_dir_all(process.join("root")).unwrap();
            symlink(program, process.join("exe")).unwrap();
            if let Some(app) = app {
                let info = format!("[Application]\nname={app}\nruntime=x\n\n[Instance]\nname=y\n");
                fs::write(process.join("root/.flatpak-info"), info).unwrap();
            }
        }
    }

    fn processes() -> (Processes, Flatpaks) {
        let dir = tempfile::tempdir().unwrap();
        let flatpaks = Flatpaks::new(dir.path().to_owned());
        (Processes { dir }, flatpaks)
    }

    #[test]
    fn a_process_says_which_app_it_is() {
        let (processes, flatpaks) = processes();
        processes.start(10, "/app/bin/player", Some("org.example.Player"));
        processes.start(11, "/app/bin/player", Some("org.example.Other"));
        processes.start(12, "/app/bin/player", None);
        processes.start(13, "/usr/bin/python3", Some("org.example.Script"));
        let app = |program, pid| flatpaks.app_of(program, Some(pid));
        assert_eq!(app("/app/bin/player", 10).unwrap(), "org.example.Player");
        assert_eq!(app("/app/bin/player", 11).unwrap(), "org.example.Other");
        assert_eq!(app("/app/bin/player", 12), None);
        assert_eq!(app("/usr/bin/python3", 13), None, "it runs for others too");
        assert!(flatpaks.apps.get().is_none(), "nobody looked at the others");
    }

    #[test]
    fn a_number_that_went_to_another_program_is_not_believed() {
        let (processes, flatpaks) = processes();
        processes.start(10, "/app/bin/other", Some("org.example.Other"));
        processes.start(11, "/app/bin/player (deleted)", Some("org.example.Player"));
        let app = flatpaks.app_of("/app/bin/player", Some(10));
        assert_eq!(app.unwrap(), "org.example.Player");
    }

    #[test]
    fn without_a_number_the_processes_are_looked_through_once() {
        let (processes, flatpaks) = processes();
        processes.start(10, "/app/bin/player", Some("org.example.Player"));
        processes.start(11, "/usr/bin/files", None);
        assert_eq!(flatpaks.app_of("/usr/bin/files", None), None);
        assert!(flatpaks.apps.get().is_none());
        let player = || flatpaks.app_of("/app/bin/player", None);
        assert_eq!(player().unwrap(), "org.example.Player");
        fs::remove_dir_all(processes.dir.path()).unwrap();
        assert_eq!(player().unwrap(), "org.example.Player");
        assert_eq!(flatpaks.app_of("/app/bin/new", None), None);
    }
}
