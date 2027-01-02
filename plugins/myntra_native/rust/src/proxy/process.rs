//! One process and no other. Numbers are given out again, so the time it was started
//! belongs to it.

use std::str::FromStr;

use serde::{Deserialize, Serialize};

use crate::base::{Failure, FailureKind};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Process {
    pub pid: u32,
    /// In whatever the system counts in.
    pub started: u64,
}

impl Process {
    pub fn current() -> Result<Self, Failure> {
        Self::running(std::process::id())
            .ok_or_else(|| Failure::new(FailureKind::Other, "proxy.no-process"))
    }

    pub fn running(pid: u32) -> Option<Self> {
        here::started(pid).map(|started| Self { pid, started })
    }

    pub fn is_alive(&self) -> bool {
        Self::running(self.pid).as_ref() == Some(self)
    }

    /// Sleeps until it is gone.
    pub fn wait(&self) -> Result<(), Failure> {
        here::wait(self)
    }

    /// Ends it without asking. Only for a watcher, which has nothing to lose while
    /// nobody else holds the record.
    pub fn stop(&self) {
        if self.is_alive() {
            kill(self.pid);
        }
        #[cfg(unix)]
        self.bury();
    }

    /// A child that has ended stays in the list until its parent asks after it. Nothing
    /// happens when it is the child of another.
    #[cfg(unix)]
    pub fn bury(&self) {
        if let Ok(pid) = i32::try_from(self.pid)
            && pid > 0
        {
            // SAFETY: nobody else waits for it, and no answer is wanted.
            unsafe { libc::waitpid(pid, std::ptr::null_mut(), 0) };
        }
    }
}

impl std::fmt::Display for Process {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}:{}", self.pid, self.started)
    }
}

impl FromStr for Process {
    type Err = ();

    fn from_str(text: &str) -> Result<Self, ()> {
        let (pid, started) = text.split_once(':').ok_or(())?;
        Ok(Self {
            pid: pid.parse().map_err(drop)?,
            started: started.parse().map_err(drop)?,
        })
    }
}

#[cfg(unix)]
fn kill(pid: u32) {
    if let Ok(pid) = i32::try_from(pid)
        && pid > 1
    {
        // SAFETY: a signal to one process; one that is gone makes the call fail.
        unsafe { libc::kill(pid, libc::SIGTERM) };
    }
}

#[cfg(windows)]
use here::kill;

#[cfg(target_os = "macos")]
mod here {
    use super::Process;
    use crate::base::Failure;

    pub fn started(pid: u32) -> Option<u64> {
        // SAFETY: plain numbers, for which zero is valid.
        let mut about: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
        let size = size_of::<libc::proc_bsdinfo>() as i32;
        // SAFETY: the structure is as long as the call is told.
        let filled = unsafe {
            libc::proc_pidinfo(
                i32::try_from(pid).ok()?,
                libc::PROC_PIDTBSDINFO,
                0,
                (&raw mut about).cast(),
                size,
            )
        };
        let is_there = filled == size && about.pbi_status != libc::SZOMB;
        is_there.then(|| about.pbi_start_tvsec * 1_000_000 + about.pbi_start_tvusec)
    }

    pub fn wait(process: &Process) -> Result<(), Failure> {
        // SAFETY: has no preconditions.
        let queue = unsafe { libc::kqueue() };
        if queue < 0 {
            return Err(Failure::last_os("proxy.wait"));
        }
        // SAFETY: a new descriptor that nobody else owns.
        let _close =
            unsafe { <std::os::fd::OwnedFd as std::os::fd::FromRawFd>::from_raw_fd(queue) };
        let exit = libc::kevent {
            ident: process.pid as usize,
            filter: libc::EVFILT_PROC,
            flags: libc::EV_ADD | libc::EV_ONESHOT,
            fflags: libc::NOTE_EXIT,
            data: 0,
            udata: std::ptr::null_mut(),
        };
        // SAFETY: one event goes in, and no more than one comes out.
        let asked =
            unsafe { libc::kevent(queue, &exit, 1, std::ptr::null_mut(), 0, std::ptr::null()) };
        // From here on its end cannot be missed, so now is the time to look.
        if asked < 0 || !process.is_alive() {
            return if process.is_alive() {
                Err(Failure::last_os("proxy.wait"))
            } else {
                Ok(())
            };
        }
        loop {
            let mut event = exit;
            // SAFETY: as above.
            let count = unsafe {
                libc::kevent(queue, std::ptr::null(), 0, &mut event, 1, std::ptr::null())
            };
            if count > 0 {
                return Ok(());
            }
            if count < 0 && std::io::Error::last_os_error().raw_os_error() != Some(libc::EINTR) {
                return Err(Failure::last_os("proxy.wait"));
            }
        }
    }
}

#[cfg(target_os = "linux")]
mod here {
    use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};

    use super::Process;
    use crate::base::Failure;

    pub fn started(pid: u32) -> Option<u64> {
        let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
        started_in(&stat)
    }

    /// The name comes second, in brackets, and may have any sign in it.
    pub(super) fn started_in(stat: &str) -> Option<u64> {
        let (_, after_name) = stat.rsplit_once(')')?;
        let mut fields = after_name.split_ascii_whitespace();
        let state = fields.next()?;
        if matches!(state, "Z" | "X" | "x") {
            return None;
        }
        fields.nth(18)?.parse().ok()
    }

    pub fn wait(process: &Process) -> Result<(), Failure> {
        // SAFETY: takes two numbers and gives a new descriptor.
        let opened = unsafe { libc::syscall(libc::SYS_pidfd_open, process.pid, 0) };
        if !process.is_alive() {
            return Ok(());
        }
        if opened < 0 {
            return Err(Failure::last_os("proxy.wait"));
        }
        // SAFETY: a new descriptor that nobody else owns.
        let process = unsafe { OwnedFd::from_raw_fd(opened as i32) };
        let mut gone = libc::pollfd {
            fd: process.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        loop {
            // SAFETY: one structure, which outlives the call.
            let count = unsafe { libc::poll(&mut gone, 1, -1) };
            if count > 0 {
                return Ok(());
            }
            if count < 0 && std::io::Error::last_os_error().raw_os_error() != Some(libc::EINTR) {
                return Err(Failure::last_os("proxy.wait"));
            }
        }
    }
}

#[cfg(windows)]
mod here {
    use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};

    use windows_sys::Win32::Foundation::{FILETIME, WAIT_OBJECT_0, WAIT_TIMEOUT};
    use windows_sys::Win32::System::Threading::{
        GetProcessTimes, INFINITE, OpenProcess, PROCESS_ACCESS_RIGHTS,
        PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE, PROCESS_TERMINATE,
        TerminateProcess, WaitForSingleObject,
    };

    use super::Process;
    use crate::base::Failure;

    fn open(pid: u32, access: PROCESS_ACCESS_RIGHTS) -> Option<OwnedHandle> {
        // SAFETY: gives a new handle, or null.
        let handle = unsafe { OpenProcess(access, 0, pid) };
        // SAFETY: not null, and nobody else owns it.
        (!handle.is_null()).then(|| unsafe { OwnedHandle::from_raw_handle(handle) })
    }

    pub fn started(pid: u32) -> Option<u64> {
        started_of(&open(
            pid,
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE,
        )?)
    }

    /// Nothing once it has ended, though the handle still tells.
    fn started_of(process: &OwnedHandle) -> Option<u64> {
        // SAFETY: the handle is open, and the call does not wait.
        if unsafe { WaitForSingleObject(process.as_raw_handle(), 0) } != WAIT_TIMEOUT {
            return None;
        }
        let mut times = [FILETIME::default(); 4];
        let [started, ended, kernel, user] = &mut times;
        // SAFETY: the handle is open, and all four outlive the call.
        let is_told =
            unsafe { GetProcessTimes(process.as_raw_handle(), started, ended, kernel, user) } != 0;
        is_told
            .then(|| u64::from(times[0].dwHighDateTime) << 32 | u64::from(times[0].dwLowDateTime))
    }

    pub fn wait(process: &Process) -> Result<(), Failure> {
        let access = PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SYNCHRONIZE;
        let Some(handle) = open(process.pid, access) else {
            return Ok(());
        };
        if started_of(&handle) != Some(process.started) {
            return Ok(());
        }
        // SAFETY: the handle is open.
        if unsafe { WaitForSingleObject(handle.as_raw_handle(), INFINITE) } != WAIT_OBJECT_0 {
            return Err(Failure::last_os("proxy.wait"));
        }
        Ok(())
    }

    pub fn kill(pid: u32) {
        if let Some(process) = open(pid, PROCESS_TERMINATE) {
            // SAFETY: the handle is open.
            unsafe { TerminateProcess(process.as_raw_handle(), 1) };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::{Child, Command, Stdio};
    use std::time::{Duration, Instant};

    fn sleeper() -> Child {
        let (program, arguments): (&str, &[&str]) = if cfg!(windows) {
            ("ping", &["-n", "60", "127.0.0.1"])
        } else {
            ("sleep", &["60"])
        };
        Command::new(program)
            .args(arguments)
            .stdout(Stdio::null())
            .spawn()
            .unwrap()
    }

    #[test]
    fn a_process_is_itself_and_no_later_one_with_its_number() {
        let me = Process::current().unwrap();
        assert!(me.is_alive());
        assert_eq!(me.to_string().parse(), Ok(me));
        let later = Process {
            started: me.started + 1,
            ..me
        };
        assert!(!later.is_alive());
        assert!("12".parse::<Process>().is_err());
    }

    #[test]
    fn its_end_is_noticed_at_once_even_before_anybody_collects_it() {
        let mut child = sleeper();
        let process = Process::running(child.id()).unwrap();
        let waiting = std::thread::spawn(move || (process.wait(), Instant::now()));
        std::thread::sleep(Duration::from_millis(50));
        let stopped = Instant::now();
        process.stop();
        let (end, noticed) = waiting.join().unwrap();
        assert_eq!(end, Ok(()));
        assert!(noticed - stopped < Duration::from_secs(1));
        assert!(!process.is_alive());
        assert_eq!(process.wait(), Ok(()));
        let _ = child.wait();
        assert!(!process.is_alive());
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn the_name_of_a_process_cannot_confuse() {
        let stat = "7 (a) b (c) S 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 4711 20";
        assert_eq!(here::started_in(stat), Some(4711));
        let zombie = stat.replace(" S ", " Z ");
        assert_eq!(here::started_in(&zombie), None);
    }
}
