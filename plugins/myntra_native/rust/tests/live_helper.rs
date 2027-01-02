//! Asking a Helper that runs with full rights, at the address where the stage looks for
//! it. The one here is this program, started as root or as a service.

mod support;

use std::io;
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

use myntra_native::api::common::start;
use myntra_native::api::helper::{HelperReply, HelperRequest};
use myntra_native::base::Failure;
use myntra_native::base::background::{block_on, spawn};
use myntra_native::helper;
use support::Check;
use system::{Installed, Listener, take_the_name};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::time::{sleep, timeout};

const CHECKS: &[Check] = &[
    ("nobody is there", || Box::pin(nobody())),
    ("somebody else with the name hears nothing", || {
        Box::pin(impostor())
    }),
    ("the real one is asked", || Box::pin(the_real_one())),
];

const LARGE: usize = 1 << 20;
static ASKED: AtomicU32 = AtomicU32::new(0);

fn main() {
    let first = std::env::args().nth(1);
    if first.as_deref() == Some("--serve") {
        system::serve();
    } else {
        support::live(CHECKS);
    }
}

fn request(path: &str, body: Option<&str>) -> HelperRequest {
    HelperRequest {
        ticket: ASKED.fetch_add(1, Ordering::SeqCst),
        method: if body.is_some() { "POST" } else { "GET" }.to_owned(),
        path: path.to_owned(),
        body: body.map(str::to_owned),
        connect_ms: 1_000,
        reply_ms: 1_000,
    }
}

async fn ask(path: &str) -> Result<HelperReply, Failure> {
    helper::send(request(path, None)).await
}

async fn code_of(path: &str) -> String {
    ask(path).await.err().expect("a failure").code
}

async fn nobody() {
    let begin = Instant::now();
    assert_eq!(code_of("/ping").await, "helper.not-there");
    assert!(begin.elapsed() < Duration::from_millis(200));
}

async fn impostor() {
    for _ in 0..3 {
        let mut name = take_the_name();
        let secret = "0123456789abcdef0123456789abcdef";
        let asking = helper::send(request("/start", Some(secret)));
        let (answer, heard) = tokio::join!(asking, async {
            let mut line = name.next().await.expect("a caller");
            let mut heard = Vec::new();
            // A pipe ends with an error where a socket just ends.
            let _ = line.read_to_end(&mut heard).await;
            heard
        });
        assert_eq!(answer.err().expect("a failure").code, "helper.impostor");
        assert_eq!(heard, b"");
    }
}

async fn the_real_one() {
    let _installed = Installed::new();
    let end = Instant::now() + Duration::from_secs(20);
    while let Err(failure) = ask("/ping").await {
        assert!(Instant::now() < end, "{failure}");
        sleep(Duration::from_millis(20)).await;
    }

    let mut taken: Vec<_> = Vec::new();
    for _ in 0..200 {
        let begin = Instant::now();
        let ready = ask("/ping").await.expect("an answer");
        taken.push(begin.elapsed());
        assert_eq!((ready.status, ready.body.as_str()), (200, "/the/helper\n"));
        assert_eq!(ready.protocol.as_deref(), Some("7"));
    }
    taken.sort_unstable();
    println!(
        "  an answer takes {:?}, at most {:?}",
        taken[100], taken[199]
    );

    let long = "x".repeat(4096);
    let echo = helper::send(request("/echo", Some(&long))).await;
    assert_eq!(echo.expect("an answer").body, long);

    for status in [400, 409, 500] {
        let refused = ask(&format!("/status/{status}")).await.expect("an answer");
        assert_eq!(refused.status, status);
        assert_eq!(refused.body, r#"{"code":"said"}"#);
    }
    let old = ask("/no-version").await.expect("an answer");
    assert_eq!((old.status, old.protocol), (400, None));

    assert_eq!(ask("/bytes").await.expect("an answer").body, "byte by byte");
    for path in ["/chunked", "/unmeasured"] {
        let long = ask(path).await.expect("an answer").body;
        assert_eq!(long.len(), LARGE, "{path}");
        assert!(long.bytes().all(|byte| byte == b'x'));
    }
    assert_eq!(code_of("/short").await, "helper.hung-up");
    assert_eq!(code_of("/hang-up").await, "helper.hung-up");

    let begin = Instant::now();
    assert_eq!(code_of("/wait").await, "helper.timed-out");
    assert!((0.99..1.5).contains(&begin.elapsed().as_secs_f64()));
    until_gone("1").await;

    cancelled_halfway().await;
    at_once().await;
    assert_eq!(code_of("/quit").await, "helper.hung-up");
}

async fn cancelled_halfway() {
    let waiting = request("/wait", None);
    let ticket = waiting.ticket;
    let call = spawn(helper::send(waiting));
    sleep(Duration::from_millis(100)).await;
    let begin = Instant::now();
    helper::cancel(ticket);
    let failure = call.await.expect("no panic").err().expect("a failure");
    assert_eq!(failure.code, "helper.cancelled");
    until_gone("2").await;
    let noticed = begin.elapsed();
    println!("  the Helper sees a cancelled call go within {noticed:?}");
    assert!(noticed < Duration::from_millis(300));
}

/// How many have left without an answer.
async fn until_gone(count: &str) {
    timeout(Duration::from_secs(5), async {
        while ask("/gone").await.expect("an answer").body != count {
            sleep(Duration::from_millis(2)).await;
        }
    })
    .await
    .expect("the Helper sees it go");
}

async fn at_once() {
    let calls: Vec<_> = (0..20)
        .map(|at| {
            let body = format!("call {at}");
            spawn(async move {
                let echo = helper::send(request("/echo", Some(&body))).await;
                assert_eq!(echo.expect("an answer").body, body);
            })
        })
        .collect();
    for call in calls {
        call.await.expect("no panic");
    }
}

/// One after the other on Windows, like the real one.
async fn answer_everybody(mut listener: Listener) {
    while let Ok(line) = listener.next().await {
        spawn(async move {
            let _ = answer(line).await;
        });
    }
}

static GONE: AtomicU32 = AtomicU32::new(0);

async fn answer(mut line: impl AsyncRead + AsyncWrite + Unpin) -> io::Result<()> {
    let (path, body) = read_request(&mut line).await?;
    let good = |body: &str| {
        let length = body.len();
        format!(
            "HTTP/1.1 200 OK\r\nX-FlClash-Helper-Protocol: 7\r\nContent-Length: {length}\r\n\r\n{body}"
        )
    };
    let reply = match path.as_str() {
        "/ping" => good("/the/helper\n"),
        "/echo" => good(&body),
        "/gone" => good(&GONE.load(Ordering::SeqCst).to_string()),
        "/no-version" => "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n".to_owned(),
        "/short" => "HTTP/1.1 200 OK\r\nContent-Length: 9\r\n\r\nhalf".to_owned(),
        "/unmeasured" => format!("HTTP/1.1 200 OK\r\n\r\n{}", "x".repeat(LARGE)),
        "/chunked" => {
            let chunk = format!("2000\r\n{}\r\n", "x".repeat(0x2000));
            let chunks = chunk.repeat(LARGE / 0x2000);
            format!("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n{chunks}0\r\n\r\n")
        }
        "/bytes" => {
            for byte in good("byte by byte").bytes() {
                line.write_all(&[byte]).await?;
                line.flush().await?;
                tokio::task::yield_now().await;
            }
            String::new()
        }
        "/hang-up" => String::new(),
        "/wait" => {
            let _ = line.read(&mut [0]).await;
            GONE.fetch_add(1, Ordering::SeqCst);
            return Ok(());
        }
        "/quit" => std::process::exit(0),
        other => match other.strip_prefix("/status/") {
            Some(status) => format!(
                "HTTP/1.1 {status} No\r\nX-FlClash-Helper-Protocol: 7\r\nContent-Length: 15\r\n\r\n{{\"code\":\"said\"}}"
            ),
            None => good(""),
        },
    };
    line.write_all(reply.as_bytes()).await?;
    system::finish(&mut line).await
}

async fn read_request(line: &mut (impl AsyncRead + Unpin)) -> io::Result<(String, String)> {
    let mut head = Vec::new();
    while !head.ends_with(b"\r\n\r\n") {
        head.push(line.read_u8().await?);
    }
    let head = String::from_utf8_lossy(&head).to_lowercase();
    let length = head
        .lines()
        .find_map(|line| line.strip_prefix("content-length:"))
        .map_or(0, |length| length.trim().parse().unwrap_or(0));
    let mut body = vec![0; length];
    line.read_exact(&mut body).await?;
    let path = head.split(' ').nth(1).unwrap_or_default().to_owned();
    Ok((path, String::from_utf8_lossy(&body).into_owned()))
}

fn this_program() -> PathBuf {
    std::env::current_exe().expect("this program")
}

fn run(program: &str, arguments: &[&str]) {
    let output = Command::new(program)
        .args(arguments)
        .output()
        .expect("the command");
    assert!(
        output.status.success(),
        "{program} {arguments:?} {output:?}"
    );
}

#[cfg(unix)]
mod system {
    use std::io;
    use std::os::unix::fs::PermissionsExt;
    use std::process::{Child, Command};

    use tokio::io::{AsyncWrite, AsyncWriteExt};
    use tokio::net::{UnixListener, UnixStream};

    use super::{answer_everybody, block_on, run, start, this_program};

    const ADDRESS: &str = if cfg!(target_os = "macos") {
        "/var/run/myntra-stage-helper.sock"
    } else {
        "/run/myntra-stage/helper.sock"
    };

    pub struct Listener(UnixListener);

    impl Listener {
        pub async fn next(&mut self) -> io::Result<UnixStream> {
            Ok(self.0.accept().await?.0)
        }
    }

    /// The place belongs to root, and points at a socket of this account.
    pub fn take_the_name() -> Listener {
        let socket = format!("/tmp/myntra-impostor-{}", std::process::id());
        let _ = std::fs::remove_file(&socket);
        let listener = UnixListener::bind(&socket).expect("a socket");
        if cfg!(target_os = "linux") {
            run("sudo", &["-n", "mkdir", "-p", "/run/myntra-stage"]);
        }
        run("sudo", &["-n", "ln", "-sf", &socket, ADDRESS]);
        Listener(listener)
    }

    pub struct Installed(Child);

    impl Installed {
        pub fn new() -> Self {
            run("sudo", &["-n", "rm", "-f", ADDRESS]);
            let helper = Command::new("sudo")
                .arg("-n")
                .arg(this_program())
                .arg("--serve")
                .spawn();
            Self(helper.expect("sudo"))
        }
    }

    impl Drop for Installed {
        fn drop(&mut self) {
            let _ = self.0.wait();
            run("sudo", &["-n", "rm", "-f", ADDRESS]);
        }
    }

    pub fn serve() {
        start("stage".to_owned(), false).expect("the stage edition");
        block_on(async {
            let listener = UnixListener::bind(ADDRESS).expect("the address");
            std::fs::set_permissions(ADDRESS, PermissionsExt::from_mode(0o666))
                .expect("a way in for everybody");
            answer_everybody(Listener(listener)).await;
        });
    }

    pub async fn finish(line: &mut (impl AsyncWrite + Unpin)) -> io::Result<()> {
        line.shutdown().await
    }
}

#[cfg(windows)]
mod system {
    use std::io;
    use std::ptr::null;
    use std::time::Duration;

    use tokio::io::{AsyncWrite, AsyncWriteExt};
    use tokio::net::windows::named_pipe::{NamedPipeServer, ServerOptions};
    use windows_sys::Win32::System::Services::{
        RegisterServiceCtrlHandlerExW, SERVICE_RUNNING, SERVICE_STATUS, SERVICE_TABLE_ENTRYW,
        SERVICE_WIN32_OWN_PROCESS, SetServiceStatus, StartServiceCtrlDispatcherW,
    };
    use windows_sys::core::PWSTR;

    use super::{answer_everybody, block_on, run, start, this_program};

    const SERVICE: &str = "MyntraStageHelper";
    const PIPE: &str = r"\\.\pipe\MyntraStageHelper";

    pub struct Listener(NamedPipeServer);

    impl Listener {
        fn open() -> Self {
            let pipe = ServerOptions::new()
                .first_pipe_instance(true)
                .create(PIPE)
                .expect("the name");
            Self(pipe)
        }

        pub async fn next(&mut self) -> io::Result<NamedPipeServer> {
            self.0.connect().await?;
            let next = ServerOptions::new().create(PIPE)?;
            Ok(std::mem::replace(&mut self.0, next))
        }
    }

    pub fn take_the_name() -> Listener {
        Listener::open()
    }

    pub struct Installed;

    impl Installed {
        pub fn new() -> Self {
            let program = format!("\"{}\" --serve", this_program().display());
            run("sc.exe", &["create", SERVICE, "binPath=", &program]);
            run("sc.exe", &["start", SERVICE]);
            Self
        }
    }

    impl Drop for Installed {
        fn drop(&mut self) {
            run("sc.exe", &["delete", SERVICE]);
        }
    }

    pub fn serve() {
        let mut name = wide(SERVICE);
        let table = [
            SERVICE_TABLE_ENTRYW {
                lpServiceName: name.as_mut_ptr(),
                lpServiceProc: Some(service),
            },
            SERVICE_TABLE_ENTRYW::default(),
        ];
        // SAFETY: the table ends with an empty entry and outlives the call.
        assert_ne!(unsafe { StartServiceCtrlDispatcherW(table.as_ptr()) }, 0);
    }

    fn wide(text: &str) -> Vec<u16> {
        text.encode_utf16().chain([0]).collect()
    }

    unsafe extern "system" fn service(_: u32, _: *mut PWSTR) {
        unsafe extern "system" fn control(
            _: u32,
            _: u32,
            _: *mut core::ffi::c_void,
            _: *mut core::ffi::c_void,
        ) -> u32 {
            0
        }
        let name = wide(SERVICE);
        let status = SERVICE_STATUS {
            dwServiceType: SERVICE_WIN32_OWN_PROCESS,
            dwCurrentState: SERVICE_RUNNING,
            ..Default::default()
        };
        // SAFETY: the name and the status are read during the calls, and the handler
        // uses nothing.
        unsafe {
            let handle = RegisterServiceCtrlHandlerExW(name.as_ptr(), Some(control), null());
            SetServiceStatus(handle, &status);
        }
        start("stage".to_owned(), false).expect("the stage edition");
        block_on(async { answer_everybody(Listener::open()).await });
    }

    /// What was not read yet is lost when a pipe is closed.
    pub async fn finish(line: &mut (impl AsyncWrite + Unpin)) -> io::Result<()> {
        line.flush().await?;
        tokio::time::sleep(Duration::from_millis(50)).await;
        Ok(())
    }
}
