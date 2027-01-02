use std::io;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};

use super::process::Process;
use crate::base::Failure;

/// This program once more, in a group of its own and without any of our files. A pipe
/// or a socket that went along would stay open after Myntra is gone, and the Core would
/// take it for alive.
pub fn start_this(arguments: &[&str]) -> Result<Process, Failure> {
    let failed = |error: io::Error| Failure::from_io("proxy.start", &error);
    let mut command = Command::new(program()?);
    command
        .args(arguments)
        .current_dir("/")
        .process_group(0)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    // SAFETY: only makes system calls, which is all that is allowed there.
    unsafe { command.pre_exec(keep_files_here) };
    let child = command.spawn().map_err(failed)?;
    Process::running(child.id()).ok_or_else(|| Failure::closed("proxy.start"))
}

#[cfg(target_os = "linux")]
fn program() -> Result<PathBuf, Failure> {
    crate::base::program::program().map(|program| program.path.clone())
}

#[cfg(target_os = "macos")]
fn program() -> Result<PathBuf, Failure> {
    std::env::current_exe().map_err(|error| Failure::from_io("proxy.start", &error))
}

#[cfg(target_os = "linux")]
fn keep_files_here() -> io::Result<()> {
    // SAFETY: takes three numbers. A system that does not know it goes on as before.
    unsafe {
        libc::syscall(
            libc::SYS_close_range,
            3,
            u32::MAX,
            libc::CLOSE_RANGE_CLOEXEC,
        )
    };
    Ok(())
}

#[cfg(target_os = "macos")]
fn keep_files_here() -> io::Result<()> {
    // SAFETY: takes numbers, and fails for those that are not open.
    unsafe {
        for file in 3..libc::getdtablesize() {
            libc::fcntl(file, libc::F_SETFD, libc::FD_CLOEXEC);
        }
    }
    Ok(())
}
