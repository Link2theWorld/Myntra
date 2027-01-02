//! The folder with the icons that were read before. What is in it says which programs
//! somebody has, so only the user can look, and no name gives a program away.

use std::cmp::Reverse;
use std::collections::HashSet;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime};

use sha2::{Digest, Sha256};

use crate::base::files::{private_dir, random_hex};

const DAY: Duration = Duration::from_secs(24 * 60 * 60);
const UNUSED_FOR: Duration = Duration::from_secs(30 * 24 * 60 * 60);

/// The folder never holds more than 20 MB: what a start finds, what may come before
/// the first tidying, and what may come before the next.
pub const KEPT: u64 = 12 * 1024 * 1024;
pub const GROWTH: u64 = 4 * 1024 * 1024;

/// To be raised when the same icon comes out differently, so that no old one stays.
const LOOK: u32 = 1;

const UNFINISHED: &str = ".unfinished";
/// Longer than any file takes to be written.
const ABANDONED_AFTER: Duration = Duration::from_secs(10 * 60);

/// The last chunk of every PNG file.
const END: [u8; 12] = [0, 0, 0, 0, b'I', b'E', b'N', b'D', 0xae, 0x42, 0x60, 0x82];

/// Which icon, in which state, at which size.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Name(String);

impl Name {
    pub fn new(id: &str, state: &str, pixels: u32) -> Self {
        let state = number(&format!("{LOOK} {state}"));
        Self(format!("{}-{state}-{pixels}.png", number(id)))
    }

    /// The same for one icon in all its states.
    fn family(&self) -> (&str, &str) {
        (&self.0[..16], &self.0[34..])
    }

    fn read(file: &str) -> Option<Self> {
        let is_number = |part: &str| {
            part.len() == 16
                && part
                    .bytes()
                    .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
        };
        let mut parts = file.strip_suffix(".png")?.split('-');
        let (id, state, pixels) = (parts.next()?, parts.next()?, parts.next()?);
        let is_name = is_number(id)
            && is_number(state)
            && parts.next().is_none()
            && pixels.parse::<u16>().is_ok();
        is_name.then(|| Self(file.to_owned()))
    }
}

/// The names outlive the version that wrote them, so this can never change.
fn number(text: &str) -> String {
    Sha256::digest(text)[..8]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

pub struct Shelf {
    dir: PathBuf,
}

impl Shelf {
    pub fn new(dir: PathBuf) -> Self {
        Self { dir }
    }

    pub fn find(&self, name: &Name) -> Option<PathBuf> {
        let path = self.dir.join(&name.0);
        let mut file = File::open(&path).ok()?;
        if !is_whole(&mut file) {
            return None;
        }
        let now = SystemTime::now();
        let used = file.metadata().and_then(|data| data.modified()).ok()?;
        if now.duration_since(used).is_ok_and(|age| age > DAY) {
            let _ = OpenOptions::new()
                .write(true)
                .open(&path)
                .and_then(|file| file.set_modified(now));
        }
        Some(path)
    }

    /// Nobody ever sees half a file. It is not forced onto the disk, which takes longer
    /// than reading the icon again: `find` does not take what a power cut spoiled.
    pub fn put(&self, name: &Name, png: &[u8]) -> io::Result<PathBuf> {
        private_dir(&self.dir)?;
        let path = self.dir.join(&name.0);
        let unfinished = self
            .dir
            .join(format!(".{}{UNFINISHED}", random_hex::<8>()?));
        let put = write_new(&unfinished, png).and_then(|()| fs::rename(&unfinished, &path));
        let Err(error) = put else {
            return Ok(path);
        };
        let _ = fs::remove_file(&unfinished);
        // Windows does not replace a file the interface is just reading.
        if File::open(&path).is_ok_and(|mut file| is_whole(&mut file)) {
            Ok(path)
        } else {
            Err(error)
        }
    }

    /// Takes away what older versions left, what was not finished, what nobody has used
    /// for long, and then the oldest until there is room.
    pub fn tidy(&self, now: SystemTime) -> io::Result<()> {
        let entries = match fs::read_dir(&self.dir) {
            Ok(entries) => entries,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
            Err(error) => return Err(error),
        };
        let mut filed = Vec::new();
        for entry in entries.flatten() {
            let Ok(data) = entry.metadata() else {
                continue;
            };
            let used = data.modified().unwrap_or(now);
            let file = entry.file_name().to_string_lossy().into_owned();
            if let Some(name) = Name::read(&file) {
                filed.push(Filed {
                    name,
                    bytes: data.len(),
                    used,
                });
            } else if !file.ends_with(UNFINISHED) || age(now, used) > ABANDONED_AFTER {
                let _ = fs::remove_file(entry.path());
            }
        }
        for name in to_remove(filed, now) {
            let _ = fs::remove_file(self.dir.join(name.0));
        }
        Ok(())
    }
}

struct Filed {
    name: Name,
    bytes: u64,
    used: SystemTime,
}

fn to_remove(mut filed: Vec<Filed>, now: SystemTime) -> Vec<Name> {
    filed.sort_by_key(|file| Reverse(file.used));
    let mut seen = HashSet::new();
    let mut room = KEPT;
    let mut removed = Vec::new();
    for file in filed {
        let (id, pixels) = file.name.family();
        let is_newest = seen.insert((id.to_owned(), pixels.to_owned()));
        let fits = file.bytes <= room;
        if is_newest && fits && age(now, file.used) <= UNUSED_FOR {
            room -= file.bytes;
        } else {
            removed.push(file.name);
        }
    }
    removed
}

/// Nothing when the clock was set back in between.
fn age(now: SystemTime, then: SystemTime) -> Duration {
    now.duration_since(then).unwrap_or_default()
}

fn is_whole(file: &mut File) -> bool {
    let mut end = [0; END.len()];
    file.seek(SeekFrom::End(-(END.len() as i64)))
        .and_then(|_| file.read_exact(&mut end))
        .is_ok()
        && end == END
}

fn write_new(path: &Path, content: &[u8]) -> io::Result<()> {
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    options.open(path)?.write_all(content)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn png(filling: usize) -> Vec<u8> {
        let mut png = vec![7; filling];
        png.extend(END);
        png
    }

    fn shelf() -> (tempfile::TempDir, Shelf) {
        let dir = tempfile::tempdir().unwrap();
        let shelf = Shelf::new(dir.path().join("app_icons"));
        (dir, shelf)
    }

    fn files(shelf: &Shelf) -> Vec<String> {
        let mut files: Vec<_> = fs::read_dir(&shelf.dir)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        files.sort();
        files
    }

    fn set_age(path: &Path, age: Duration) {
        let file = OpenOptions::new().write(true).open(path).unwrap();
        file.set_modified(SystemTime::now() - age).unwrap();
    }

    #[test]
    fn a_name_is_the_same_in_every_version_and_tells_nothing() {
        let name = Name::new("/Applications/Browser.app", "1/2", 104);
        assert_eq!(name.0, "fdab20136e2f9326-d158609b25fdaab6-104.png");
        assert_eq!(Name::read(&name.0), Some(name));
        for other in [
            "0123456789abcdef_1797637030_52.png",
            "default_0_52.png",
            "0123456789abcdef-0123456789abcdef-52.jpg",
            "0123456789ABCDEF-0123456789abcdef-52.png",
            "0123456789abcdef-0123456789abcdef-x.png",
            "0123456789abcdef-0123456789abcdef-52-1.png",
            "0123456789abcdef-52.png",
        ] {
            assert_eq!(Name::read(other), None, "{other}");
        }
    }

    #[test]
    fn what_was_put_is_found_until_the_program_changes() {
        let (_dir, shelf) = shelf();
        let name = Name::new("a", "1", 52);
        assert_eq!(shelf.find(&name), None);
        let path = shelf.put(&name, &png(9)).unwrap();
        assert_eq!(shelf.find(&name), Some(path.clone()));
        assert_eq!(fs::read(path).unwrap(), png(9));
        assert_eq!(shelf.find(&Name::new("a", "2", 52)), None);
        assert_eq!(shelf.find(&Name::new("a", "1", 104)), None);
        assert_eq!(files(&shelf).len(), 1);
    }

    #[test]
    fn half_a_file_is_not_taken_and_is_written_again() {
        let (_dir, shelf) = shelf();
        let name = Name::new("a", "1", 52);
        let path = shelf.put(&name, &png(100)).unwrap();
        for spoiled in [&png(100)[..60], &[0; 112], b"", b"short"] {
            fs::write(&path, spoiled).unwrap();
            assert_eq!(shelf.find(&name), None);
        }
        shelf.put(&name, &png(100)).unwrap();
        assert_eq!(shelf.find(&name), Some(path));
    }

    #[test]
    fn a_crash_in_the_middle_of_writing_leaves_nothing_for_good() {
        let (_dir, shelf) = shelf();
        shelf.put(&Name::new("a", "1", 52), &png(9)).unwrap();
        let left = shelf.dir.join(format!(".0011223344556677{UNFINISHED}"));
        let writing = shelf.dir.join(format!(".8899aabbccddeeff{UNFINISHED}"));
        fs::write(&left, b"half").unwrap();
        fs::write(&writing, b"half").unwrap();
        set_age(&left, Duration::from_secs(60 * 60));
        shelf.tidy(SystemTime::now()).unwrap();
        assert!(!left.exists());
        assert!(writing.exists(), "another thread is at it");
        assert_eq!(files(&shelf).len(), 2);
    }

    #[test]
    fn a_file_that_cannot_be_replaced_counts_when_it_is_whole() {
        let (_dir, shelf) = shelf();
        let name = Name::new("a", "1", 52);
        let taken = shelf.dir.join(&name.0);
        fs::create_dir_all(taken.join("inside")).unwrap();
        assert!(shelf.put(&name, &png(9)).is_err());
        assert_eq!(files(&shelf), [name.0], "and nothing unfinished stays");
    }

    #[test]
    fn what_older_versions_left_goes() {
        let (_dir, shelf) = shelf();
        let path = shelf.put(&Name::new("a", "1", 52), &png(9)).unwrap();
        for old in ["0123456789abcdef_1797637030_52.png", "default_0_52.png"] {
            fs::write(shelf.dir.join(old), png(9)).unwrap();
        }
        shelf.tidy(SystemTime::now()).unwrap();
        assert_eq!(files(&shelf).len(), 1);
        assert!(path.exists());
    }

    #[test]
    fn only_the_latest_state_of_an_icon_stays() {
        let (_dir, shelf) = shelf();
        let old = shelf.put(&Name::new("a", "1", 52), &png(9)).unwrap();
        set_age(&old, Duration::from_secs(60));
        let new = shelf.put(&Name::new("a", "2", 52), &png(9)).unwrap();
        let large = shelf.put(&Name::new("a", "1", 104), &png(9)).unwrap();
        let other = shelf.put(&Name::new("b", "1", 52), &png(9)).unwrap();
        shelf.tidy(SystemTime::now()).unwrap();
        assert!(!old.exists());
        assert!(new.exists() && large.exists() && other.exists());
    }

    #[test]
    fn an_icon_nobody_used_for_a_month_goes_and_a_used_one_stays() {
        let (_dir, shelf) = shelf();
        let unused = shelf.put(&Name::new("a", "1", 52), &png(9)).unwrap();
        let name = Name::new("b", "1", 52);
        let used = shelf.put(&name, &png(9)).unwrap();
        for path in [&unused, &used] {
            set_age(path, UNUSED_FOR + DAY);
        }
        assert_eq!(shelf.find(&name).as_ref(), Some(&used));
        shelf.tidy(SystemTime::now()).unwrap();
        assert!(!unused.exists());
        assert!(used.exists());
    }

    #[test]
    fn the_oldest_make_room() {
        let now = SystemTime::now();
        let filed: Vec<_> = (0..30)
            .map(|index| Filed {
                name: Name::new(&index.to_string(), "1", 52),
                bytes: 1024 * 1024,
                used: now - Duration::from_secs(index * 60),
            })
            .collect();
        let expected: Vec<_> = filed[12..].iter().map(|file| file.name.clone()).collect();
        assert_eq!(to_remove(filed, now), expected);
    }

    #[test]
    fn a_clock_that_was_set_back_removes_nothing() {
        let now = SystemTime::now();
        let filed = vec![Filed {
            name: Name::new("a", "1", 52),
            bytes: 1,
            used: now + UNUSED_FOR,
        }];
        assert!(to_remove(filed, now).is_empty());
    }

    #[cfg(unix)]
    #[test]
    fn nobody_else_can_look_into_it_even_if_they_could_before() {
        use std::os::unix::fs::PermissionsExt;
        let (_dir, shelf) = shelf();
        fs::create_dir(&shelf.dir).unwrap();
        fs::set_permissions(&shelf.dir, fs::Permissions::from_mode(0o755)).unwrap();
        let path = shelf.put(&Name::new("a", "1", 52), &png(9)).unwrap();
        let mode = |path: &Path| fs::metadata(path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode(&shelf.dir), 0o700);
        assert_eq!(mode(&path), 0o600);
    }

    #[cfg(windows)]
    #[test]
    fn a_file_that_is_being_read_counts_as_put() {
        use std::os::windows::fs::OpenOptionsExt;
        use windows_sys::Win32::Storage::FileSystem::FILE_SHARE_READ;
        let (_dir, shelf) = shelf();
        let name = Name::new("a", "1", 52);
        let path = shelf.put(&name, &png(9)).unwrap();
        let _reading = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .open(&path)
            .unwrap();
        assert_eq!(shelf.put(&name, &png(9)).unwrap(), path);
        assert_eq!(files(&shelf).len(), 1);
    }
}
