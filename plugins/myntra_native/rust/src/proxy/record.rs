//! What was there before Myntra took the proxy settings over. It is on the disk before
//! anything is touched, so whoever comes after a crash can go on from it.

use std::fs::{self, File, OpenOptions};
use std::io;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

use super::layout::halfway_back;
use super::process::Process;
use super::system::{Place, Settings};
use crate::base::{Failure, FailureKind, files};
use crate::wiring::Farewell;

const FORMAT: u32 = 1;
const NAME: &str = "system-proxy.json";
const LOCK: &str = "system-proxy.lock";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Record {
    pub format: u32,
    /// The Myntra that holds the settings.
    pub owner: Process,
    pub watcher: Option<Process>,
    /// The user wants to be connected. As long as this is so nothing is put back, or
    /// the browser would go out directly.
    pub is_wanted: bool,
    #[serde(default)]
    pub farewell: Option<Farewell>,
    /// Every place was tried. Until then those that are as before were not reached yet.
    #[serde(default)]
    pub is_complete: bool,
    /// When the watcher last opened Myntra again, in seconds since 1970.
    #[serde(default)]
    pub reopened: Option<u64>,
    /// What the user asked for, for a place that turns up later.
    pub port: u16,
    pub bypass: Vec<String>,
    pub held: Vec<Held>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Held {
    pub place: Place,
    pub before: Settings,
    /// The last is what should be there. Any earlier one may still be, when Myntra went
    /// in the middle of a change.
    pub ours: Vec<Settings>,
}

impl Held {
    pub fn expect(&mut self, settings: Settings) {
        self.ours.retain(|earlier| *earlier != settings);
        self.ours.push(settings);
    }
}

impl Record {
    pub fn new(owner: Process) -> Self {
        Self {
            format: FORMAT,
            owner,
            watcher: None,
            is_wanted: true,
            farewell: None,
            is_complete: false,
            reopened: None,
            port: 0,
            bypass: Vec::new(),
            held: Vec::new(),
        }
    }

    /// Nothing may be put back: whoever comes next connects again.
    pub fn goes_on(&self) -> bool {
        self.is_wanted && self.farewell != Some(Farewell::Quit)
    }

    /// Once somebody has begun to put things back, what lies on the way there is ours too,
    /// and not a change that the user has made.
    pub fn expect_halfway_back(&mut self) {
        if self.is_wanted {
            return;
        }
        for held in &mut self.held {
            let halfway = halfway_back(held.place.layout, &held.before);
            if !halfway.is_empty() && !held.ours.contains(&halfway) {
                held.ours.insert(0, halfway);
            }
        }
    }

    pub fn held_at(&self, id: &str) -> Option<&Held> {
        self.held.iter().find(|held| held.place.id == id)
    }
}

#[derive(Debug, PartialEq)]
pub enum Kept {
    Nothing,
    /// Broken, or from a version that came later.
    Unreadable,
    Record(Record),
}

/// Keeps other processes out until it is dropped. A process that ends lets go by itself.
#[must_use]
pub struct Lock(#[expect(dead_code, reason = "closing it unlocks")] Option<File>);

impl Lock {
    #[cfg(test)]
    pub fn pretended() -> Self {
        Self(None)
    }
}

/// Where the record lies.
pub trait Shelf {
    /// Everything that reads the record and then acts on it does both under this.
    fn lock(&mut self, patience: Duration) -> Result<Lock, Failure>;
    fn load(&mut self) -> Result<Kept, Failure>;
    fn save(&mut self, record: &Record) -> Result<(), Failure>;
    fn clear(&mut self) -> Result<(), Failure>;
}

pub struct Folder(PathBuf);

impl Folder {
    pub fn new(folder: PathBuf) -> Self {
        Self(folder)
    }

    fn made(&self) -> io::Result<&PathBuf> {
        if !self.0.is_dir() {
            files::private_dir(&self.0)?;
        }
        Ok(&self.0)
    }
}

impl Shelf for Folder {
    fn lock(&mut self, patience: Duration) -> Result<Lock, Failure> {
        let failed = |error: io::Error| Failure::from_io("proxy.lock", &error);
        let file = OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(self.made().map_err(failed)?.join(LOCK))
            .map_err(failed)?;
        let end = Instant::now() + patience;
        loop {
            match file.try_lock() {
                Ok(()) => return Ok(Lock(Some(file))),
                Err(fs::TryLockError::Error(error)) => return Err(failed(error)),
                Err(fs::TryLockError::WouldBlock) if Instant::now() >= end => {
                    return Err(Failure::new(FailureKind::Busy, "proxy.in-use"));
                }
                Err(fs::TryLockError::WouldBlock) => {
                    std::thread::sleep(Duration::from_millis(5));
                }
            }
        }
    }

    fn load(&mut self) -> Result<Kept, Failure> {
        let content = match fs::read(self.0.join(NAME)) {
            Ok(content) => content,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(Kept::Nothing),
            Err(error) => return Err(Failure::from_io("proxy.record", &error)),
        };
        Ok(match serde_json::from_slice::<Record>(&content) {
            Ok(record)
                if record.format == FORMAT
                    && record.held.iter().all(|held| !held.ours.is_empty()) =>
            {
                Kept::Record(record)
            }
            _ => Kept::Unreadable,
        })
    }

    fn save(&mut self, record: &Record) -> Result<(), Failure> {
        serde_json::to_vec_pretty(record)
            .map_err(io::Error::other)
            .and_then(|content| files::replace(&self.made()?.join(NAME), &content))
            .map_err(|error| Failure::from_io("proxy.record", &error))
    }

    fn clear(&mut self) -> Result<(), Failure> {
        // What a crash in the middle of `save` left.
        for entry in fs::read_dir(&self.0).into_iter().flatten().flatten() {
            let name = entry.file_name();
            if name.to_string_lossy().starts_with(&format!(".{NAME}.")) {
                let _ = fs::remove_file(entry.path());
            }
        }
        match fs::remove_file(self.0.join(NAME)) {
            Err(error) if error.kind() != io::ErrorKind::NotFound => {
                Err(Failure::from_io("proxy.record", &error))
            }
            _ => Ok(()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::proxy::layout::{Layout, tests::untouched};

    fn a_record() -> Record {
        let me = Process::current().unwrap();
        let before = untouched(Layout::Mac);
        Record {
            watcher: Some(me),
            reopened: Some(5),
            held: vec![Held {
                place: Place {
                    id: "A-1".to_owned(),
                    name: "Wi-Fi / 网".to_owned(),
                    layout: Layout::Mac,
                    is_unsure: false,
                    is_copy: false,
                },
                ours: vec![Layout::Mac.ours(&before, 7890, &[]).settings],
                before,
            }],
            ..Record::new(me)
        }
    }

    #[test]
    fn a_record_comes_back_as_it_was_and_only_the_user_can_read_it() {
        let dir = tempfile::tempdir().unwrap();
        let mut folder = Folder::new(dir.path().join("not there yet"));
        assert_eq!(folder.load(), Ok(Kept::Nothing));
        folder.save(&a_record()).unwrap();
        assert_eq!(folder.load(), Ok(Kept::Record(a_record())));
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let about = fs::metadata(folder.0.join(NAME)).unwrap();
            assert_eq!(about.permissions().mode() & 0o777, 0o600);
        }
        fs::write(folder.0.join(format!(".{NAME}.ab.unfinished")), b"x").unwrap();
        folder.clear().unwrap();
        folder.clear().unwrap();
        assert_eq!(folder.load(), Ok(Kept::Nothing));
        assert_eq!(fs::read_dir(&folder.0).unwrap().count(), 0);
    }

    #[test]
    fn a_broken_record_and_one_from_later_are_not_believed() {
        let dir = tempfile::tempdir().unwrap();
        let mut folder = Folder::new(dir.path().to_owned());
        let mut later = a_record();
        later.format += 1;
        folder.save(&later).unwrap();
        assert_eq!(folder.load(), Ok(Kept::Unreadable));
        let mut empty = a_record();
        empty.held[0].ours.clear();
        folder.save(&empty).unwrap();
        assert_eq!(folder.load(), Ok(Kept::Unreadable));
        let whole = serde_json::to_vec(&a_record()).unwrap();
        for length in [0, 1, whole.len() / 2, whole.len() - 1] {
            fs::write(dir.path().join(NAME), &whole[..length]).unwrap();
            assert_eq!(folder.load(), Ok(Kept::Unreadable), "{length}");
        }
    }

    #[test]
    fn one_at_a_time() {
        let dir = tempfile::tempdir().unwrap();
        let mut one = Folder::new(dir.path().to_owned());
        let mut other = Folder::new(dir.path().to_owned());
        let soon = Duration::from_millis(20);
        let held = one.lock(soon).unwrap();
        let busy = other.lock(soon).err().unwrap();
        assert_eq!(busy.kind, FailureKind::Busy);
        drop(held);
        assert!(other.lock(soon).is_ok());
    }
}
