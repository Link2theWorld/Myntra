//! The servers for names, which the kernel knows nothing about.

use std::collections::BTreeSet;
use std::ffi::CString;
use std::fs;
use std::io;
use std::net::IpAddr;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use tokio::io::Interest;
use tokio::io::unix::AsyncFd;

const FILE: &str = "/etc/resolv.conf";
/// What systemd asks when the file above only names systemd.
const BEHIND_SYSTEMD: &str = "/run/systemd/resolve/resolv.conf";

pub fn read() -> Vec<String> {
    let listed = servers(&fs::read_to_string(FILE).unwrap_or_default());
    let is_local = |server: &String| server.parse().is_ok_and(|ip: IpAddr| ip.is_loopback());
    if !listed.is_empty()
        && listed.iter().all(is_local)
        && let Ok(behind) = fs::read_to_string(BEHIND_SYSTEMD)
    {
        return servers(&behind);
    }
    listed
}

fn servers(text: &str) -> Vec<String> {
    text.lines()
        .filter_map(|line| {
            let mut words = line.split_whitespace();
            (words.next() == Some("nameserver")).then(|| words.next())?
        })
        .map(str::to_owned)
        .collect()
}

/// Both files are replaced rather than written to, so it is their folders that are
/// watched.
pub struct News(AsyncFd<OwnedFd>);

impl News {
    pub fn open() -> io::Result<Self> {
        // SAFETY: has no preconditions.
        let handle = unsafe { libc::inotify_init1(libc::IN_NONBLOCK | libc::IN_CLOEXEC) };
        if handle < 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: it was just opened, and nobody else knows it.
        let handle = unsafe { OwnedFd::from_raw_fd(handle) };
        // SAFETY: what owns a handle has the same one, and has it open, all the time.
        let handle = unsafe { AsyncFd::register_with_interest(handle, Interest::READABLE) }?;
        let news = Self(handle);
        news.watch();
        Ok(news)
    }

    /// The first file is often a link, and may lead somewhere else from now on. To
    /// watch a folder again changes nothing, and one that is missing is left out.
    fn watch(&self) {
        const CHANGES: u32 = libc::IN_CLOSE_WRITE
            | libc::IN_CREATE
            | libc::IN_DELETE
            | libc::IN_MOVED_TO
            | libc::IN_ONLYDIR;
        let behind_link = fs::canonicalize(FILE).unwrap_or_else(|_| PathBuf::from(FILE));
        let folders: BTreeSet<&Path> = [Path::new(FILE), Path::new(BEHIND_SYSTEMD), &behind_link]
            .into_iter()
            .filter_map(Path::parent)
            .collect();
        for folder in folders {
            if let Ok(folder) = CString::new(folder.as_os_str().as_bytes()) {
                // SAFETY: the path is nul-terminated and outlives the call.
                unsafe {
                    libc::inotify_add_watch(self.0.as_raw_fd(), folder.as_ptr(), CHANGES);
                }
            }
        }
    }

    pub async fn heard(&mut self) -> io::Result<()> {
        loop {
            let mut events = [0u8; 4096];
            let mut ready = self.0.readable().await?;
            let read = ready.try_io(|handle| {
                // SAFETY: the length is that of the buffer.
                let read = unsafe {
                    libc::read(handle.as_raw_fd(), events.as_mut_ptr().cast(), events.len())
                };
                usize::try_from(read).map_err(|_| io::Error::last_os_error())
            });
            drop(ready);
            if let Ok(read) = read
                && is_about_servers(&events[..read?])
            {
                self.watch();
                return Ok(());
            }
        }
    }
}

/// An event is four numbers, of which the last is the length of the name after them.
/// One without a name says that events were lost, or that a folder went away.
fn is_about_servers(events: &[u8]) -> bool {
    const NUMBERS: usize = 16;
    let mut rest = events;
    while let Some((numbers, more)) = rest.split_at_checked(NUMBERS) {
        let length = [12, 13, 14, 15].map(|at| numbers[at]);
        let length = u32::from_ne_bytes(length) as usize;
        let (name, next) = more.split_at_checked(length).unwrap_or((more, &[]));
        rest = next;
        let name = name.split(|&byte| byte == 0).next().unwrap_or_default();
        if name.is_empty() || name.ends_with(b"resolv.conf") {
            return true;
        }
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_lines_that_name_a_server_count() {
        let text = "# nameserver 9.9.9.9\nsearch home\n nameserver  192.168.1.1 \n\
                    nameserver fe80::1%eth0\nnameserver\noptions edns0\n";
        assert_eq!(servers(text), ["192.168.1.1", "fe80::1%eth0"]);
        assert_eq!(servers(""), Vec::<String>::new());
    }

    fn event(name: &str) -> Vec<u8> {
        let length = if name.is_empty() {
            0
        } else {
            (name.len() + 1).next_multiple_of(16)
        };
        let mut event = vec![0; 16 + length];
        event[12..16].copy_from_slice(&(length as u32).to_ne_bytes());
        event[16..16 + name.len()].copy_from_slice(name.as_bytes());
        event
    }

    #[test]
    fn other_files_in_the_folder_do_not_matter() {
        assert!(!is_about_servers(&event("passwd")));
        assert!(!is_about_servers(&event("resolv.conf.tmp")));
        let events = [event("passwd"), event("stub-resolv.conf")].concat();
        assert!(is_about_servers(&events));
        assert!(is_about_servers(&event("resolv.conf")));
        assert!(is_about_servers(&event("")));
        assert!(!is_about_servers(&[]));
    }
}
