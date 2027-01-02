//! One pipe, one end of it, and only for this account.

use std::ffi::c_void;
use std::future::Future;
use std::io::{self, IoSlice};
use std::os::windows::io::AsRawHandle;
use std::ptr::{null, null_mut};

use tokio::net::windows::named_pipe::{NamedPipeServer, ServerOptions};
use windows_sys::Win32::Foundation::{
    CloseHandle, ERROR_ACCESS_DENIED, ERROR_PIPE_BUSY, HANDLE, LocalFree,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    GetTokenInformation, PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES, TOKEN_QUERY, TOKEN_USER,
    TokenUser,
};
use windows_sys::Win32::System::IO::CancelIoEx;
use windows_sys::Win32::System::Pipes::GetNamedPipeClientProcessId;
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

use super::admission::{Caller, Door};
use super::line::Wire;
use super::rules::random_name;
use crate::base::win::{text_at, wide};
use crate::base::{Failure, FailureKind, background, edition};

const TRIES: usize = 4;
const BUFFER: u32 = 64 << 10;

pub struct PipeDoor {
    /// Away while somebody is being looked at.
    pipe: Option<NamedPipeServer>,
}

pub async fn open_door() -> Result<(PipeDoor, String), Failure> {
    let prefix = edition::chosen()?.windows_core_pipe;
    let access = background::blocking(Access::only_us).await?;
    for _ in 0..TRIES {
        let name = format!(r"\\.\pipe\{prefix}{}", random_name()?);
        match open(&name, &access) {
            Ok(pipe) => return Ok((PipeDoor { pipe: Some(pipe) }, name)),
            Err(error) if is_taken(&error) => log::warn!("somebody has the name already"),
            Err(error) => return Err(Failure::from_io("channel.no-place", &error)),
        }
    }
    Err(Failure::new(FailureKind::Busy, "channel.name-taken"))
}

/// Being the first and the only one keeps others from serving the same name next to us.
fn open(name: &str, access: &Access) -> io::Result<NamedPipeServer> {
    let mut attributes = SECURITY_ATTRIBUTES {
        nLength: size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: access.0,
        bInheritHandle: 0,
    };
    // SAFETY: the attributes and the descriptor they point to outlive the call.
    unsafe {
        ServerOptions::new()
            .first_pipe_instance(true)
            .max_instances(1)
            .reject_remote_clients(true)
            .in_buffer_size(BUFFER)
            .out_buffer_size(BUFFER)
            .create_with_security_attributes_raw(name, (&raw mut attributes).cast::<c_void>())
    }
}

fn is_taken(error: &io::Error) -> bool {
    [ERROR_ACCESS_DENIED, ERROR_PIPE_BUSY]
        .iter()
        .any(|code| error.raw_os_error() == Some(*code as i32))
}

impl Door for PipeDoor {
    type Line = NamedPipeServer;
    const AT_ONCE: usize = 1;

    async fn next(&mut self) -> io::Result<(NamedPipeServer, Caller)> {
        let Some(pipe) = &self.pipe else {
            return std::future::pending().await;
        };
        if let Err(error) = pipe.connect().await {
            // Or the next try finds the pipe as this one has left it.
            let _ = pipe.disconnect();
            return Err(error);
        }
        let Some(pipe) = self.pipe.take() else {
            return Err(io::ErrorKind::NotConnected.into());
        };
        let mut pid = 0;
        // SAFETY: the handle is open for as long as `pipe` is there.
        let is_known = unsafe { GetNamedPipeClientProcessId(pipe.as_raw_handle(), &mut pid) } != 0;
        let caller = Caller {
            is_allowed: true,
            pid: (is_known && pid != 0).then_some(pid),
        };
        Ok((pipe, caller))
    }

    /// Keeps the pipe, so that its name is never free for somebody else.
    fn turn_away(&mut self, line: NamedPipeServer) {
        if let Err(error) = line.disconnect() {
            log::warn!("could not send somebody away: {error}");
        }
        self.pipe = Some(line);
    }
}

impl Wire for NamedPipeServer {
    fn readable(&self) -> impl Future<Output = io::Result<()>> + Send {
        self.readable()
    }

    fn writable(&self) -> impl Future<Output = io::Result<()>> + Send {
        self.writable()
    }

    fn take(&self, into: &mut Vec<u8>) -> io::Result<usize> {
        self.try_read_buf(into)
    }

    fn put(&self, pieces: &[IoSlice<'_>]) -> io::Result<usize> {
        self.try_write_vectored(pieces)
    }

    /// Or a write that the core never reads would keep the pipe open.
    fn let_go(&self) {
        // SAFETY: the handle is open for as long as `self` is borrowed.
        unsafe { CancelIoEx(self.as_raw_handle(), null()) };
    }
}

/// Who may open the pipe: this account, and the system, whose service starts the core.
struct Access(PSECURITY_DESCRIPTOR);

// SAFETY: a block of memory that nobody changes, owned by this.
unsafe impl Send for Access {}
// SAFETY: as above.
unsafe impl Sync for Access {}

impl Access {
    fn only_us() -> Result<Self, Failure> {
        let refused = || Failure::last_os("channel.no-place");
        let rules = wide(format!(
            "D:P(A;;GRGW;;;SY)(A;;GRGW;;;{})",
            account().ok_or_else(refused)?
        ));
        let mut descriptor = null_mut();
        // SAFETY: the text is nul-terminated, and both pointers outlive the call.
        let is_made = unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                rules.as_ptr(),
                SDDL_REVISION_1,
                &mut descriptor,
                null_mut(),
            )
        };
        if is_made == 0 {
            return Err(refused());
        }
        Ok(Self(descriptor))
    }
}

impl Drop for Access {
    fn drop(&mut self) {
        // SAFETY: the function that made it says to free it like this, and it is done once.
        unsafe { LocalFree(self.0) };
    }
}

/// The security identifier of the user, as text. The system keeps why there is none.
fn account() -> Option<String> {
    let mut token: HANDLE = null_mut();
    // SAFETY: the process itself is always open, and the pointer outlives the call.
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
        return None;
    }
    // A user and the longest identifier there is.
    let mut about = [0u64; 32];
    let mut needed = 0;
    // SAFETY: as many bytes as said, aligned for what is put there.
    let is_read = unsafe {
        GetTokenInformation(
            token,
            TokenUser,
            about.as_mut_ptr().cast(),
            size_of_val(&about) as u32,
            &mut needed,
        )
    } != 0;
    // SAFETY: opened above, and closed once.
    unsafe { CloseHandle(token) };
    if !is_read {
        return None;
    }
    // SAFETY: the call succeeded, so this is what is there.
    let user = unsafe { &*about.as_ptr().cast::<TOKEN_USER>() };
    let mut text = null_mut();
    // SAFETY: the identifier points into `about`, and `text` outlives the call.
    if unsafe { ConvertSidToStringSidW(user.User.Sid, &mut text) } == 0 {
        return None;
    }
    // SAFETY: a call that succeeds gives a nul-terminated string.
    let account = unsafe { text_at(text) };
    // SAFETY: the function that made it says to free it like this.
    unsafe { LocalFree(text.cast()) };
    Some(account)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::windows::named_pipe::{ClientOptions, NamedPipeClient};

    fn door(name: &str) -> (PipeDoor, String) {
        let name = format!(r"\\.\pipe\MyntraTest_{name}_{}", std::process::id());
        let pipe = open(&name, &Access::only_us().unwrap()).unwrap();
        (PipeDoor { pipe: Some(pipe) }, name)
    }

    /// A pipe that was hung up takes nobody until it is waited on again.
    async fn call(door: &mut PipeDoor, name: &str) -> (NamedPipeClient, NamedPipeServer) {
        let client = async {
            loop {
                match ClientOptions::new().open(name) {
                    Ok(client) => break client,
                    Err(error) if is_taken(&error) => tokio::task::yield_now().await,
                    Err(error) => panic!("{error}"),
                }
            }
        };
        let (client, arrived) = tokio::join!(client, door.next());
        (client, arrived.unwrap().0)
    }

    #[test]
    fn the_account_has_an_identifier() {
        assert!(account().unwrap().starts_with("S-1-5-"));
    }

    #[tokio::test]
    async fn nobody_can_serve_the_same_name_next_to_us() {
        let (_door, name) = door("only");
        for is_first in [true, false] {
            let second = ServerOptions::new()
                .first_pipe_instance(is_first)
                .create(&name)
                .unwrap_err();
            assert!(is_taken(&second), "{second}");
        }
        let taken = open(&name, &Access::only_us().unwrap()).unwrap_err();
        assert!(is_taken(&taken), "{taken}");
    }

    #[tokio::test]
    async fn the_caller_is_this_process() {
        let (mut door, name) = door("caller");
        let _client = ClientOptions::new().open(&name).unwrap();
        let (_line, caller) = door.next().await.unwrap();
        assert_eq!(caller.pid, Some(std::process::id()));
    }

    /// Neither what one of them has said nor how it left reaches the next one.
    #[tokio::test]
    async fn the_next_caller_starts_afresh() {
        let (mut door, name) = door("afresh");
        for round in 0..200_u32 {
            let (mut stranger, mut line) = call(&mut door, &name).await;
            stranger.write_all(&[round as u8; 9]).await.unwrap();
            let mut seen = [0; 1];
            line.read_exact(&mut seen).await.unwrap();
            assert_eq!(seen, [round as u8]);
            match round % 3 {
                0 => drop(stranger),
                1 => line.write_all(&[1; 5]).await.unwrap(),
                _ => {}
            }
            door.turn_away(line);
        }
        let (mut core, mut line) = call(&mut door, &name).await;
        core.write_all(b"core").await.unwrap();
        let mut said = [0; 4];
        line.read_exact(&mut said).await.unwrap();
        assert_eq!(&said, b"core");
    }

    #[tokio::test]
    async fn somebody_who_left_before_being_seen_blocks_nobody() {
        for round in 0..20 {
            let (mut door, name) = door(&format!("left{round}"));
            let mut stranger = ClientOptions::new().open(&name).unwrap();
            if round % 2 == 0 {
                stranger.write_all(b"hello").await.unwrap();
            }
            drop(stranger);
            if let Ok((line, _)) = door.next().await {
                door.turn_away(line);
            }
            let (mut core, mut line) = call(&mut door, &name).await;
            core.write_all(b"core").await.unwrap();
            let mut said = [0; 4];
            line.read_exact(&mut said).await.unwrap();
            assert_eq!(&said, b"core");
        }
    }

    /// While it is being looked at, and between two callers.
    #[tokio::test]
    async fn the_name_is_never_free() {
        let (mut door, name) = door("held");
        for _ in 0..100 {
            let (client, line) = call(&mut door, &name).await;
            drop(client);
            assert!(ServerOptions::new().create(&name).is_err());
            door.turn_away(line);
            assert!(ServerOptions::new().create(&name).is_err());
        }
    }

    #[tokio::test]
    async fn the_name_is_free_again_afterwards() {
        let (door, name) = door("gone");
        drop(door);
        let end = tokio::time::Instant::now() + Duration::from_millis(100);
        while ServerOptions::new()
            .first_pipe_instance(true)
            .create(&name)
            .is_err()
        {
            assert!(tokio::time::Instant::now() < end, "the name is still taken");
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
    }
}
