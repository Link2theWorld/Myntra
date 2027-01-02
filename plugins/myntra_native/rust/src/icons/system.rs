use std::fs;
use std::io::ErrorKind;
use std::path::Path;
use std::time::UNIX_EPOCH;

use crate::base::Failure;

pub const SMALLEST: u32 = 16;
pub const LARGEST: u32 = 256;

pub struct Asked {
    /// Empty for the icon of programs in general.
    pub program: String,
    #[cfg_attr(
        not(target_os = "linux"),
        expect(dead_code, reason = "only Flatpak asks")
    )]
    pub pid: Option<u32>,
    pub pixels: u32,
}

/// Whose icon it is, found without reading the icon.
pub struct Subject<O> {
    /// Stays the same when the program is updated.
    pub id: String,
    /// Changes whenever the icon may have changed.
    pub state: String,
    pub origin: O,
}

pub enum Drawn {
    /// A PNG file, square, and about as large as was asked for.
    Own(Vec<u8>),
    /// The system gave the one for programs in general.
    #[cfg_attr(windows, allow(dead_code, reason = "Windows says it has none"))]
    General,
}

/// What a system has to be able to do. Both may wait for the disk, and an error means
/// that the next one who asks tries again.
pub trait Source: Send + Sync + 'static {
    type Origin: Send + 'static;

    /// Runs for every question, answered before or not, so it reads as little as it can.
    fn locate(&self, asked: &Asked) -> Result<Option<Subject<Self::Origin>>, Failure>;

    fn draw(&self, origin: &Self::Origin, pixels: u32) -> Result<Option<Drawn>, Failure>;
}

pub fn unreadable(error: &std::io::Error) -> Failure {
    Failure::from_io("icons.unreadable", error)
}

/// Another text after every change to the file, and none when there is no file.
pub fn state_of(path: &Path) -> Result<Option<String>, Failure> {
    let data = match fs::metadata(path) {
        Ok(data) => data,
        Err(error) if is_missing(error.kind()) => return Ok(None),
        Err(error) => return Err(unreadable(&error)),
    };
    let changed = data.modified().map_err(|error| unreadable(&error))?;
    let changed = match changed.duration_since(UNIX_EPOCH) {
        Ok(since) => since.as_nanos(),
        Err(before) => before.duration().as_nanos(),
    };
    Ok(Some(format!("{changed}/{}", data.len())))
}

pub fn is_missing(kind: ErrorKind) -> bool {
    matches!(
        kind,
        ErrorKind::NotFound | ErrorKind::NotADirectory | ErrorKind::InvalidFilename
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_that_is_not_there_has_no_state_and_a_changed_one_another() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("Info.plist");
        assert_eq!(state_of(&path), Ok(None));
        fs::write(&path, b"1.0").unwrap();
        let first = state_of(&path).unwrap();
        assert_eq!(state_of(&path).unwrap(), first);
        fs::write(&path, b"1.0.1").unwrap();
        assert_ne!(state_of(&path).unwrap(), first);
        assert_eq!(state_of(&path.join("below a file")), Ok(None));
    }
}
