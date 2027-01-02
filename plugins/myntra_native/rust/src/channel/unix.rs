//! A socket in a folder that nobody else can look into.

use std::collections::HashSet;
use std::fs::{self, DirBuilder, Permissions};
use std::future::Future;
use std::io::{self, IoSlice};
use std::os::fd::AsRawFd;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{DirBuilderExt, FileTypeExt, MetadataExt, PermissionsExt};
use std::os::unix::net::UnixListener as BlockingListener;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, SystemTime};

#[cfg(target_os = "linux")]
use tokio::io::Interest;
use tokio::net::{UnixListener, UnixStream};
use tokio::time::{sleep, timeout};

use super::admission::{Caller, Door};
use super::line::Wire;
use super::rules::{locked, random_name};
use crate::base::{Failure, FailureKind, background};

/// What fits into a socket address, without the nul at its end.
const LONGEST_PATH: usize = 103;
const FALLBACK: &str = "/tmp";
const FOLDER: &str = "Myntra";
/// The Helper refuses to start a core for a socket with a name unlike this.
const SOCKET: &str = "MyntraSocket_";
const ENDING: &str = ".sock";

#[cfg(target_os = "macos")]
const OWN_FOLDER: &str = "TMPDIR";
#[cfg(target_os = "linux")]
const OWN_FOLDER: &str = "XDG_RUNTIME_DIR";

pub struct SocketDoor {
    listener: UnixListener,
    account: u32,
    _place: Place,
}

pub async fn open_door() -> Result<(SocketDoor, String), Failure> {
    let (listener, place) = background::blocking(|| {
        let own = std::env::var_os(OWN_FOLDER).map(PathBuf::from);
        bind(own.as_deref(), Path::new(FALLBACK))
    })
    .await?;
    let address = place
        .socket
        .to_str()
        .ok_or_else(|| Failure::new(FailureKind::Invalid, "channel.no-place"))?
        .to_owned();
    if let Some(folder) = place.socket.parent() {
        sweep_once(folder);
    }
    sweep_once(Path::new(FALLBACK));
    let door = SocketDoor {
        listener: UnixListener::from_std(listener)
            .map_err(|error| Failure::from_io("channel.no-place", &error))?,
        account: account(),
        _place: place,
    };
    Ok((door, address))
}

impl Door for SocketDoor {
    type Line = UnixStream;
    const AT_ONCE: usize = 8;

    async fn next(&mut self) -> io::Result<(UnixStream, Caller)> {
        loop {
            let (line, _) = self.listener.accept().await?;
            // Somebody who left at once is nobody any more.
            let Ok(caller) = line.peer_cred() else {
                continue;
            };
            let pid = caller
                .pid()
                .and_then(|pid| u32::try_from(pid).ok())
                .filter(|pid| *pid != 0);
            let is_allowed = [0, self.account].contains(&caller.uid());
            #[cfg(target_os = "macos")]
            widen(&line);
            return Ok((line, Caller { is_allowed, pid }));
        }
    }

    fn turn_away(&mut self, _line: UnixStream) {}
}

/// The eight kilobytes that macOS gives a socket cost a switch of threads each. With
/// more, large messages go out several times as fast, and it works without as well.
#[cfg(target_os = "macos")]
fn widen(line: &UnixStream) {
    let room: libc::c_int = 256 << 10;
    // SAFETY: the socket is open, and the number outlives the call.
    unsafe {
        libc::setsockopt(
            line.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_SNDBUF,
            (&raw const room).cast(),
            size_of::<libc::c_int>() as libc::socklen_t,
        );
    }
}

impl Wire for UnixStream {
    fn readable(&self) -> impl Future<Output = io::Result<()>> + Send {
        self.readable()
    }

    fn writable(&self) -> impl Future<Output = io::Result<()>> + Send {
        self.writable()
    }

    fn take(&self, into: &mut Vec<u8>) -> io::Result<usize> {
        self.try_read_buf(into)
    }

    #[cfg(target_os = "macos")]
    fn put(&self, pieces: &[IoSlice<'_>]) -> io::Result<usize> {
        self.try_write_vectored(pieces)
    }

    /// `writev` ends the program when the other side has gone, unless it has told the
    /// system not to. On a Mac the sockets are told.
    #[cfg(target_os = "linux")]
    fn put(&self, pieces: &[IoSlice<'_>]) -> io::Result<usize> {
        self.try_io(Interest::WRITABLE, || {
            // SAFETY: made of numbers and pointers that may all be zero.
            let mut message: libc::msghdr = unsafe { std::mem::zeroed() };
            message.msg_iov = pieces.as_ptr().cast_mut().cast();
            message.msg_iovlen = pieces.len();
            // SAFETY: an `IoSlice` is laid out like an `iovec`, and the pieces are only
            // read, during the call.
            let written = unsafe { libc::sendmsg(self.as_raw_fd(), &message, libc::MSG_NOSIGNAL) };
            usize::try_from(written).map_err(|_| io::Error::last_os_error())
        })
    }
}

/// Takes its files with it.
#[derive(Debug)]
struct Place {
    socket: PathBuf,
    folder: Option<PathBuf>,
}

impl Drop for Place {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.socket);
        if let Some(folder) = &self.folder {
            let _ = fs::remove_dir(folder);
        }
    }
}

fn bind(own: Option<&Path>, fallback: &Path) -> Result<(BlockingListener, Place), Failure> {
    let name = format!("{SOCKET}{}{ENDING}", random_name()?);
    if let Some(socket) = own.and_then(|own| place_in(own, &name)) {
        match listen(socket, None) {
            Ok(bound) => return Ok(bound),
            Err(error) => log::warn!("no socket in the folder of this account: {error}"),
        }
    }
    let folder = make_folder(fallback)?;
    let socket = folder.join(name);
    listen(socket, Some(folder)).map_err(|error| Failure::from_io("channel.no-place", &error))
}

/// The folder keeps everybody else out from the start, so the socket never stands open
/// while its own permissions are being set.
fn listen(socket: PathBuf, folder: Option<PathBuf>) -> io::Result<(BlockingListener, Place)> {
    let place = Place { socket, folder };
    if place.socket.as_os_str().len() > LONGEST_PATH {
        return Err(io::ErrorKind::InvalidFilename.into());
    }
    let listener = BlockingListener::bind(&place.socket)?;
    fs::set_permissions(&place.socket, Permissions::from_mode(0o600))?;
    listener.set_nonblocking(true)?;
    Ok((listener, place))
}

/// The real path where it is short enough, since a link could lead elsewhere by the
/// time the core follows it. The one of a Mac only fits as it is given.
fn place_in(folder: &Path, name: &str) -> Option<PathBuf> {
    if !folder.is_absolute() {
        return None;
    }
    let real = fs::canonicalize(folder).ok()?;
    let about = fs::metadata(&real).ok()?;
    let is_private = about.is_dir() && about.uid() == account() && about.mode() & 0o077 == 0;
    if !is_private || !is_out_of_reach(&real) {
        return None;
    }
    [&real, folder]
        .into_iter()
        .map(|folder| folder.join(name))
        .find(|socket| socket.as_os_str().as_bytes().len() <= LONGEST_PATH)
}

fn make_folder(below: &Path) -> Result<PathBuf, Failure> {
    let refused = |error: io::Error| Failure::from_io("channel.no-place", &error);
    let real = fs::canonicalize(below).map_err(refused)?;
    let folder = below.join(format!("{FOLDER}_{}", random_name()?));
    if !is_out_of_reach(&real.join(FOLDER)) {
        return Err(Failure::new(FailureKind::Denied, "channel.no-place")
            .with_detail(format!("others can move what is in {}", real.display())));
    }
    DirBuilder::new()
        .mode(0o700)
        .create(&folder)
        .map_err(refused)?;
    Ok(folder)
}

/// Nobody else can put something of theirs in the place of a folder further up.
fn is_out_of_reach(path: &Path) -> bool {
    path.ancestors().skip(1).all(|folder| {
        fs::metadata(folder).is_ok_and(|about| {
            let is_trusted = [0, account()].contains(&about.uid());
            let is_shared = about.mode() & 0o022 != 0 && about.mode() & 0o1000 == 0;
            is_trusted && !is_shared
        })
    })
}

fn account() -> u32 {
    // SAFETY: has no preconditions.
    unsafe { libc::geteuid() }
}

/// Once for each folder. What is found there is from before this program started.
fn sweep_once(folder: &Path) {
    if cfg!(test) {
        return;
    }
    static SWEPT: Mutex<Option<HashSet<PathBuf>>> = Mutex::new(None);
    let is_new = locked(&SWEPT)
        .get_or_insert_default()
        .insert(folder.to_owned());
    if is_new {
        let folder = folder.to_owned();
        background::spawn(async move { sweep(folder).await });
    }
}

/// Clears away what a Myntra that was killed has left. One that is running answers.
async fn sweep(folder: PathBuf) {
    let found = background::blocking(move || Ok(leftovers(&folder))).await;
    let Ok((sockets, folders)) = found else {
        return;
    };
    for socket in sockets {
        if is_dead(&socket).await && fs::remove_file(&socket).is_ok() {
            log::info!("cleared away {}", socket.display());
        }
    }
    for folder in folders {
        // Fails for one that still has something in it.
        let _ = fs::remove_dir(folder);
    }
}

/// Between binding and listening a socket refuses too, so it is asked twice.
async fn is_dead(socket: &Path) -> bool {
    for pause in [Duration::ZERO, Duration::from_millis(50)] {
        sleep(pause).await;
        let answer = timeout(Duration::from_secs(1), UnixStream::connect(socket)).await;
        let is_refused =
            matches!(answer, Ok(Err(error)) if error.kind() == io::ErrorKind::ConnectionRefused);
        if !is_refused {
            return false;
        }
    }
    true
}

fn leftovers(folder: &Path) -> (Vec<PathBuf>, Vec<PathBuf>) {
    const BEING_MADE: Duration = Duration::from_secs(60);
    let mut sockets = sockets_in(folder);
    let mut folders = Vec::new();
    for (path, about) in entries(folder) {
        let is_old = about
            .modified()
            .is_ok_and(|at| SystemTime::now().duration_since(at).unwrap_or_default() > BEING_MADE);
        if about.is_dir() && is_old && name_of(&path).starts_with(FOLDER) {
            sockets.extend(sockets_in(&path));
            folders.push(path);
        }
    }
    (sockets, folders)
}

fn sockets_in(folder: &Path) -> Vec<PathBuf> {
    entries(folder)
        .filter(|(path, about)| {
            let name = name_of(path);
            about.file_type().is_socket() && name.starts_with(SOCKET) && name.ends_with(ENDING)
        })
        .map(|(path, _)| path)
        .collect()
}

/// Of this account only, and never through a link.
fn entries(folder: &Path) -> impl Iterator<Item = (PathBuf, fs::Metadata)> {
    fs::read_dir(folder)
        .into_iter()
        .flatten()
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().as_bytes().starts_with(FOLDER.as_bytes()))
        .filter_map(|entry| Some((entry.path(), entry.metadata().ok()?)))
        .filter(|(_, about)| about.uid() == account())
}

fn name_of(path: &Path) -> &str {
    path.file_name()
        .and_then(|name| name.to_str())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;
    use tempfile::TempDir;

    /// Short enough for the sockets in it, unlike the temporary folder of a Mac.
    fn folder() -> TempDir {
        let folder = tempfile::Builder::new()
            .prefix("mn")
            .rand_bytes(5)
            .tempdir_in("/tmp")
            .unwrap();
        fs::set_permissions(folder.path(), Permissions::from_mode(0o700)).unwrap();
        folder
    }

    fn mode(path: &Path) -> u32 {
        fs::symlink_metadata(path).unwrap().mode() & 0o7777
    }

    fn count(folder: &Path) -> usize {
        fs::read_dir(folder).unwrap().count()
    }

    #[test]
    fn the_socket_is_this_accounts_alone_and_goes_with_the_channel() {
        let own = folder();
        let (listener, place) = bind(Some(own.path()), Path::new("/nowhere")).unwrap();
        assert!(
            place
                .socket
                .starts_with(fs::canonicalize(own.path()).unwrap())
        );
        assert_eq!(mode(&place.socket), 0o600);
        let name = name_of(&place.socket);
        let digits = name.strip_prefix(SOCKET).unwrap();
        let digits = digits.strip_suffix(ENDING).unwrap();
        assert_eq!(digits.len(), 32);
        assert!(digits.bytes().all(|digit| digit.is_ascii_hexdigit()));
        drop((listener, place));
        assert_eq!(count(own.path()), 0);
    }

    #[test]
    fn a_folder_that_others_can_use_is_not_used() {
        let (own, fallback) = (folder(), folder());
        let long = own.path().join("x".repeat(60));
        let file = own.path().join("file");
        fs::write(&file, "").unwrap();
        fs::create_dir(&long).unwrap();
        fs::set_permissions(&long, Permissions::from_mode(0o700)).unwrap();
        let open = own.path().join("open");
        fs::create_dir(&open).unwrap();
        let below = open.join("private");
        fs::create_dir(&below).unwrap();
        fs::set_permissions(&below, Permissions::from_mode(0o700)).unwrap();
        fs::set_permissions(&open, Permissions::from_mode(0o770)).unwrap();
        for wrong in [
            None,
            Some(Path::new("relative")),
            Some(Path::new("/no/such/folder")),
            Some(Path::new("/")),
            Some(&*file),
            Some(&*long),
            Some(&*open),
            Some(&*below),
        ] {
            let (listener, place) = bind(wrong, fallback.path()).unwrap();
            let made = place.folder.clone().unwrap();
            assert!(place.socket.starts_with(&made), "{wrong:?}");
            assert_eq!(mode(&made), 0o700);
            assert_eq!(mode(&place.socket), 0o600);
            drop((listener, place));
            assert_eq!(count(fallback.path()), 0, "{wrong:?}");
        }
    }

    #[test]
    fn a_link_to_a_good_folder_is_followed_once_and_for_all() {
        let (own, links) = (folder(), folder());
        let link = links.path().join("link");
        symlink(own.path(), &link).unwrap();
        let (_listener, place) = bind(Some(&link), Path::new("/nowhere")).unwrap();
        assert!(
            place
                .socket
                .starts_with(fs::canonicalize(own.path()).unwrap())
        );
    }

    /// Each of these letters is three bytes.
    #[test]
    fn a_path_is_as_long_as_its_bytes() {
        let own = folder();
        let real = fs::canonicalize(own.path()).unwrap();
        let spare = LONGEST_PATH - real.as_os_str().len() - SOCKET.len() - 32 - ENDING.len() - 2;
        let fits = own.path().join("x".repeat(spare));
        let not = own.path().join("文".repeat(spare / 3 + 5));
        for folder in [&fits, &not] {
            fs::create_dir(folder).unwrap();
            fs::set_permissions(folder, Permissions::from_mode(0o700)).unwrap();
        }
        let name = format!("{SOCKET}{}{ENDING}", "0".repeat(32));
        let found = place_in(&fits, &name).unwrap();
        assert_eq!(found.as_os_str().len(), LONGEST_PATH);
        assert!(BlockingListener::bind(&found).is_ok());
        assert_eq!(place_in(&not, &name), None);
    }

    #[test]
    fn no_place_at_all_says_so() {
        let failure = bind(None, Path::new("/no/such/folder")).unwrap_err();
        assert_eq!(failure.code, "channel.no-place");
        assert!(failure.os_code.is_some());
    }

    #[tokio::test]
    async fn only_what_nobody_answers_at_is_cleared_away() {
        let own = folder();
        let at = |name: &str| own.path().join(name);
        let dead = at("MyntraSocket_1.sock");
        drop(BlockingListener::bind(&dead).unwrap());
        let alive = at("MyntraSocket_2.sock");
        let _listener = BlockingListener::bind(&alive).unwrap();
        let others = at("Other_1.sock");
        drop(BlockingListener::bind(&others).unwrap());
        let file = at("MyntraSocket_3.sock");
        fs::write(&file, "").unwrap();
        let old = at("Myntra_old");
        fs::create_dir(&old).unwrap();
        drop(BlockingListener::bind(old.join("MyntraSocket_4.sock")).unwrap());
        let kept = at("MyntraNotes");
        fs::create_dir(&kept).unwrap();
        fs::write(kept.join("note"), "").unwrap();
        let young = at("Myntra_young");
        fs::create_dir(&young).unwrap();
        for folder in [&old, &kept] {
            let hour_ago = SystemTime::now() - Duration::from_secs(3600);
            fs::File::open(folder)
                .unwrap()
                .set_modified(hour_ago)
                .unwrap();
        }

        sweep(own.path().to_owned()).await;

        assert!(!dead.exists() && !old.exists());
        for path in [alive, others, file, kept, young] {
            assert!(path.exists(), "{}", path.display());
        }
    }
}
