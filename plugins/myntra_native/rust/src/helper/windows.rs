use std::fs::OpenOptions;
use std::io;
use std::os::windows::fs::OpenOptionsExt;
use std::os::windows::io::{AsRawHandle, FromRawHandle, IntoRawHandle, OwnedHandle};
use std::time::Duration;

use tokio::net::windows::named_pipe::NamedPipeClient;
use windows_sys::Win32::Foundation::{
    ERROR_ACCESS_DENIED, ERROR_FILE_NOT_FOUND, ERROR_INVALID_PARAMETER, ERROR_PIPE_BUSY,
    WAIT_TIMEOUT,
};
use windows_sys::Win32::Storage::FileSystem::{
    FILE_FLAG_OVERLAPPED, FILE_GENERIC_READ, FILE_WRITE_ATTRIBUTES, FILE_WRITE_DATA, FILE_WRITE_EA,
    SECURITY_IDENTIFICATION,
};
use windows_sys::Win32::System::Pipes::GetNamedPipeServerProcessId;
use windows_sys::Win32::System::Threading::{
    OpenProcess, PROCESS_SYNCHRONIZE, WaitForSingleObject,
};

use super::http::broken;
use crate::base::win::service_process_id;
use crate::base::{Failure, FailureKind, background, edition};

const FIRST_PAUSE: Duration = Duration::from_millis(5);
const LONGEST_PAUSE: Duration = Duration::from_millis(50);
/// GENERIC_WRITE also asks to create further instances of the pipe, which the
/// Helper lets no client do (`CLIENT_ACCESS` in its `peer.rs`).
const ACCESS: u32 = FILE_GENERIC_READ | FILE_WRITE_DATA | FILE_WRITE_EA | FILE_WRITE_ATTRIBUTES;

pub fn is_running(pid: u32) -> bool {
    // SAFETY: gives a handle of its own, or null.
    let process = unsafe { OpenProcess(PROCESS_SYNCHRONIZE, 0, pid) };
    if process.is_null() {
        return !is(&io::Error::last_os_error(), ERROR_INVALID_PARAMETER);
    }
    // SAFETY: not null, and nobody else owns it.
    let process = unsafe { OwnedHandle::from_raw_handle(process) };
    // SAFETY: the handle is open.
    unsafe { WaitForSingleObject(process.as_raw_handle(), 0) == WAIT_TIMEOUT }
}

/// The pipe has the name of the service.
pub async fn reach() -> Result<NamedPipeClient, Failure> {
    reach_service(edition::chosen()?.windows_helper).await
}

async fn reach_service(service: &'static str) -> Result<NamedPipeClient, Failure> {
    let pipe = format!(r"\\.\pipe\{service}");
    let mut pause = FIRST_PAUSE;
    let line = loop {
        match open(&pipe) {
            Ok(line) => break line,
            Err(error) if is(&error, ERROR_PIPE_BUSY) => {
                tokio::time::sleep(pause).await;
                pause = (pause * 2).min(LONGEST_PAUSE);
            }
            Err(error) => return Err(refused(&error)),
        }
    };
    ensure_served_by(&line, service).await?;
    Ok(line)
}

fn is(error: &io::Error, code: u32) -> bool {
    error.raw_os_error() == Some(code as i32)
}

fn refused(error: &io::Error) -> Failure {
    if is(error, ERROR_FILE_NOT_FOUND) {
        let mut failure = Failure::from_io("helper.not-there", error);
        failure.kind = FailureKind::NotReady;
        failure
    } else if is(error, ERROR_ACCESS_DENIED) {
        Failure::from_io("helper.denied", error)
    } else {
        broken(error)
    }
}

fn open(pipe: &str) -> io::Result<NamedPipeClient> {
    let file = OpenOptions::new()
        .access_mode(ACCESS)
        .custom_flags(FILE_FLAG_OVERLAPPED)
        .security_qos_flags(SECURITY_IDENTIFICATION)
        .open(pipe)?;
    // SAFETY: the handle is a pipe opened for overlapped I/O, and this owns it.
    unsafe { NamedPipeClient::from_raw_handle(file.into_raw_handle()) }
}

/// Any program can take the name while the Helper is not running, and would be
/// handed what the app asks for. Only an administrator can register the service
/// that has the pipe's name, so its process is the one to talk to.
async fn ensure_served_by(line: &NamedPipeClient, service: &'static str) -> Result<(), Failure> {
    let mut server = 0;
    // SAFETY: the handle is open for as long as `line` is borrowed.
    if unsafe { GetNamedPipeServerProcessId(line.as_raw_handle(), &mut server) } == 0 {
        return Err(broken(&io::Error::last_os_error()));
    }
    let expected = background::blocking(move || Ok(service_process_id(service))).await?;
    if expected.is_some_and(|process| process != 0 && process == server) {
        Ok(())
    } else {
        Err(Failure::new(FailureKind::Denied, "helper.impostor")
            .with_detail(format!("process {server} answers, and not the service")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::AsyncReadExt;
    use tokio::net::windows::named_pipe::ServerOptions;

    #[test]
    fn asks_for_no_right_to_serve_the_pipe() {
        assert_eq!(ACCESS, 0x0012_019b);
    }

    #[tokio::test]
    async fn no_helper_is_not_ready() {
        let missing = reach_service("MyntraNoSuchHelper").await.unwrap_err();
        assert_eq!(missing.code, "helper.not-there");
        assert_eq!(missing.kind, FailureKind::NotReady);
    }

    /// There is no service of that name, so whoever has the pipe is somebody else.
    #[tokio::test]
    async fn somebody_else_with_the_name_hears_nothing() {
        let mut server = ServerOptions::new()
            .first_pipe_instance(true)
            .create(r"\\.\pipe\MyntraImpostorTest")
            .unwrap();
        let refused = reach_service("MyntraImpostorTest").await.unwrap_err();
        assert_eq!(refused.code, "helper.impostor");
        assert!(refused.detail.contains(&std::process::id().to_string()));
        server.connect().await.unwrap();
        let mut heard = Vec::new();
        let read = server.read_to_end(&mut heard).await;
        assert!(heard.is_empty(), "{read:?}");
    }

    /// The Helper serves one after the other.
    #[tokio::test]
    async fn a_busy_helper_is_asked_again() {
        let pipe = r"\\.\pipe\MyntraBusyTest";
        let server = ServerOptions::new().max_instances(1).create(pipe).unwrap();
        let first = open(pipe).unwrap();
        server.connect().await.unwrap();
        let second = tokio::spawn(reach_service("MyntraBusyTest"));
        tokio::time::sleep(Duration::from_millis(100)).await;
        assert!(!second.is_finished());
        drop(first);
        server.disconnect().unwrap();
        server.connect().await.unwrap();
        assert_eq!(second.await.unwrap().unwrap_err().code, "helper.impostor");
    }
}
