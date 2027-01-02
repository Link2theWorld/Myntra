//! The line to the core where it takes a real system: other accounts, programs that are
//! killed, how long things take and how much memory. Everything else is checked next to
//! the code, and runs anywhere.

mod support;

use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, LazyLock};
use std::time::{Duration, Instant};

use hmac::{Hmac, KeyInit, Mac};
use myntra_native::api::channel::{ChannelAddress, ChannelEvent, ChannelEventKind, SendOutcome};
use myntra_native::api::common::start;
use myntra_native::base::background::{self, block_on};
use myntra_native::channel;
use sha2::Sha256;
use support::Check;
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
use tokio::task::spawn_blocking;
use tokio::time::{sleep, timeout};

const CHECKS: &[Check] = &[
    // First, because a folder is swept once.
    ("a killed Myntra leaves nothing behind", || {
        Box::pin(killed_runs())
    }),
    ("another account gets nowhere", || {
        Box::pin(another_account())
    }),
    ("a core the Helper started gets in", || {
        Box::pin(a_core_run_by_root())
    }),
    ("the process is known five seconds late, or never", || {
        Box::pin(late_process())
    }),
    ("those who say nothing do not keep the core out", || {
        Box::pin(silent_crowd())
    }),
    ("an interface that stands still costs no memory", || {
        Box::pin(standing_still())
    }),
    #[cfg(unix)]
    ("a channel that has nothing to do sleeps", || {
        Box::pin(idle())
    }),
    ("a core that leaves while it is written to", || {
        Box::pin(leaving_in_between())
    }),
];

fn main() {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    let words: Vec<_> = arguments.iter().map(String::as_str).collect();
    match words[..] {
        ["--call", address] => println!("{}", call_as_a_stranger(address)),
        ["--core", address] => play_the_core(address, &line_of(&mut io::stdin().lock()), |pid| {
            println!("{pid}");
        }),
        #[cfg(windows)]
        ["--call", address, file] => {
            let out = Path::new(file).with_extension("out");
            std::fs::write(out, call_as_a_stranger(address)).expect("a place for it");
        }
        #[cfg(windows)]
        ["--core", address, file] => {
            let secret = std::fs::read_to_string(file).expect("the secret");
            play_the_core(address, &secret, |pid| {
                let out = Path::new(file).with_extension("out");
                std::fs::write(out, pid.to_string()).expect("a place for it");
            });
        }
        ["--hold"] => hold_a_channel(),
        _ => {
            if words.contains(&"--ignored") {
                prepare();
            }
            support::live(CHECKS);
        }
    }
}

/// Like in the real program, where nobody has told the system to ignore a broken pipe.
/// The folder is the checks' own, so they may open it up to others.
#[cfg(unix)]
fn prepare() {
    use std::os::unix::fs::PermissionsExt;

    let folder = tempfile::Builder::new()
        .prefix("mn")
        .tempdir_in("/tmp")
        .expect("a folder")
        .keep();
    std::fs::set_permissions(&folder, PermissionsExt::from_mode(0o700)).expect("a private one");
    let variable = if cfg!(target_os = "macos") {
        "TMPDIR"
    } else {
        "XDG_RUNTIME_DIR"
    };
    // SAFETY: nothing else runs yet.
    unsafe {
        std::env::set_var(variable, &folder);
        libc::signal(libc::SIGPIPE, libc::SIG_DFL);
    }
}

#[cfg(windows)]
fn prepare() {}

#[cfg(unix)]
type Line = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Line = std::fs::File;

#[cfg(unix)]
fn connect(address: &str) -> io::Result<Line> {
    Line::connect(address)
}

#[cfg(windows)]
fn connect(address: &str) -> io::Result<Line> {
    const PIPE_BUSY: i32 = 231;
    let end = Instant::now() + Duration::from_secs(10);
    loop {
        match Line::options().read(true).write(true).open(address) {
            Err(error) if error.raw_os_error() == Some(PIPE_BUSY) && Instant::now() < end => {
                std::thread::sleep(Duration::from_millis(5));
            }
            done => return done,
        }
    }
}

fn say(line: &mut Line, body: &[u8]) -> io::Result<()> {
    line.write_all(&[&(body.len() as u32).to_le_bytes(), body].concat())
}

fn hear(line: &mut Line) -> io::Result<Vec<u8>> {
    let mut head = [0; 4];
    line.read_exact(&mut head)?;
    let mut body = vec![0; u32::from_le_bytes(head) as usize];
    line.read_exact(&mut body)?;
    Ok(body)
}

/// The core's side of the proofs, written down a second time from the description.
fn join(address: &str, secret: &str) -> io::Result<Line> {
    let prove = |side: u8, a: &[u8], b: &[u8]| {
        let mut mac = Hmac::<Sha256>::new_from_slice(secret.as_bytes()).expect("a key");
        mac.update(&[b"concord-ipc/1", &[side][..], a, b].concat());
        mac.finalize().into_bytes()
    };
    let mut line = connect(address)?;
    let mine = [5; 16];
    say(&mut line, &mine)?;
    let said = hear(&mut line)?;
    assert_eq!(said.len(), 48);
    let (theirs, proof) = said.split_at(16);
    assert_eq!(proof, &prove(2, &mine, theirs)[..]);
    say(&mut line, &prove(1, &mine, theirs))?;
    Ok(line)
}

/// What somebody of another account gets to see.
fn call_as_a_stranger(address: &str) -> String {
    let met = match connect(address) {
        Err(error) => format!("refused {}", error.raw_os_error().unwrap_or_default()),
        Ok(mut line) => {
            let _ = say(&mut line, &[1; 16]);
            match line.read(&mut [0; 4]) {
                Ok(read) if read > 0 => "let in".to_owned(),
                _ => "sent away".to_owned(),
            }
        }
    };
    #[cfg(windows)]
    {
        let name = address.rsplit('\\').next().unwrap_or_default();
        let is_listed = std::fs::read_dir(r"\\.\pipe\")
            .expect("the pipes")
            .flatten()
            .any(|entry| entry.file_name().to_string_lossy() == name);
        let served = block_on(async {
            tokio::net::windows::named_pipe::ServerOptions::new()
                .create(address)
                .map_or_else(|error| error.raw_os_error(), |_| Some(0))
        });
        format!("{met}, listed {is_listed}, serving {served:?}")
    }
    #[cfg(unix)]
    met
}

fn play_the_core(address: &str, secret: &str, tell: impl Fn(u32)) {
    tell(std::process::id());
    let mut line = join(address, secret).expect("a way in");
    say(&mut line, b"a core").expect("a listener");
    let _ = hear(&mut line);
}

/// A Myntra that has opened a channel and stays until it is killed.
fn hold_a_channel() {
    start("stage".to_owned(), false).expect("the stage edition");
    let opened = block_on(channel::open()).expect("a channel");
    println!("{}\n{}", opened.address, opened.secret);
    channel::listen(opened.id, |_| true);
    channel::core_started(opened.id, None);
    std::thread::sleep(Duration::from_secs(600));
}

struct Other(Child);

impl Other {
    fn run(mut command: Command) -> (Self, BufReader<std::process::ChildStdout>) {
        let mut child = command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("another program");
        let output = BufReader::new(child.stdout.take().expect("its output"));
        (Self(child), output)
    }

    fn holding() -> (Self, String, String) {
        let mut command = Command::new(this_program());
        command.arg("--hold");
        let (other, mut output) = Self::run(command);
        (other, line_of(&mut output), line_of(&mut output))
    }
}

impl Drop for Other {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn line_of(output: &mut impl BufRead) -> String {
    let mut line = String::new();
    output.read_line(&mut line).expect("a line");
    line.trim_end().to_owned()
}

fn this_program() -> PathBuf {
    std::env::current_exe().expect("this program")
}

struct Interface {
    opened: ChannelAddress,
    events: UnboundedReceiver<ChannelEvent>,
}

async fn open() -> Interface {
    let opened = channel::open().await.expect("a channel");
    let (into, events) = unbounded_channel();
    channel::listen(opened.id, move |event| into.send(event).is_ok());
    Interface { opened, events }
}

impl Interface {
    async fn expect(&mut self, kind: ChannelEventKind) -> ChannelEvent {
        let event = timeout(Duration::from_secs(30), self.events.recv())
            .await
            .expect("in time")
            .expect("an event");
        assert_eq!(event.kind, kind);
        event
    }

    /// All calls are made in the background: they wait for what the channel does, which
    /// may be next in line on this very thread.
    async fn call(&self) -> Line {
        let address = self.opened.address.clone();
        let calling = spawn_blocking(move || connect(&address));
        calling.await.expect("no panic").expect("a way in")
    }

    async fn let_in(&self) -> Line {
        let (address, secret) = (self.opened.address.clone(), self.opened.secret.clone());
        let joining = spawn_blocking(move || join(&address, &secret));
        joining.await.expect("no panic").expect("a way in")
    }

    async fn join(&mut self, pid: Option<u32>) -> Line {
        channel::core_started(self.opened.id, pid);
        let core = self.let_in().await;
        self.expect(ChannelEventKind::Connected).await;
        core
    }

    fn is_there(&self) -> bool {
        is_there(&self.opened.address)
    }
}

fn is_there(address: &str) -> bool {
    if cfg!(unix) {
        Path::new(address).exists()
    } else {
        let name = address.rsplit('\\').next().unwrap_or_default();
        std::fs::read_dir(r"\\.\pipe\")
            .expect("the pipes")
            .flatten()
            .any(|entry| entry.file_name().to_string_lossy() == name)
    }
}

async fn eventually(what: &str, is_so: impl Fn() -> bool) {
    let end = Instant::now() + Duration::from_secs(10);
    while !is_so() {
        assert!(Instant::now() < end, "never came true: {what}");
        sleep(Duration::from_millis(10)).await;
    }
}

async fn killed_runs() {
    let (waiting, left, _) = Other::holding();
    let (connected, address, secret) = Other::holding();
    let (_running, kept, kept_secret) = Other::holding();
    let mut core = join(&address, &secret).expect("a way in");
    assert!(is_there(&left) && is_there(&kept));

    drop(waiting);
    assert_eq!(
        is_there(&left),
        cfg!(unix),
        "a socket stays, a pipe does not"
    );
    let begin = Instant::now();
    drop(connected);
    assert!(hear(&mut core).is_err());
    let noticed = begin.elapsed();
    println!("  the core notices after {noticed:?}");
    assert!(noticed < Duration::from_secs(1));

    let ours = open().await;
    eventually("what was left is gone", || !is_there(&left)).await;
    assert!(is_there(&kept) && ours.is_there());
    channel::close(ours.opened.id).await;
    let mut core = join(&kept, &kept_secret).expect("the running one still answers");
    say(&mut core, b"hello").expect("the running one still listens");
}

#[cfg(unix)]
async fn another_account() {
    use std::os::unix::fs::PermissionsExt;

    async fn call(address: &str) -> String {
        let mut command = Command::new("sudo");
        command.args(["-n", "-u", "nobody"]);
        command.arg(program_for_everybody());
        command.args(["--call", address]);
        // Nothing may wait here, for the answer comes from this program.
        let calling = spawn_blocking(move || command.output());
        let output = calling.await.expect("no panic").expect("sudo");
        String::from_utf8_lossy(&output.stdout).trim().to_owned()
    }

    let mut interface = open().await;
    let address = interface.opened.address.clone();
    assert_eq!(call(&address).await, format!("refused {}", libc::EACCES));

    // Without the permissions there is still the question who it is.
    let socket = Path::new(&address);
    let folder = socket.parent().expect("a folder");
    let allow = |path: &Path, mode| {
        std::fs::set_permissions(path, PermissionsExt::from_mode(mode)).expect("permissions");
    };
    allow(folder, 0o711);
    assert_eq!(call(&address).await, format!("refused {}", libc::EACCES));
    allow(socket, 0o666);
    assert_eq!(call(&address).await, "sent away");
    allow(folder, 0o700);

    let _core = interface.join(Some(std::process::id())).await;
    channel::close(interface.opened.id).await;
}

/// As a service that has an account of its own, and no rights.
#[cfg(windows)]
async fn another_account() {
    let mut interface = open().await;
    let said = Task::run(r"NT AUTHORITY\LOCAL SERVICE", "--call", &interface.opened)
        .outcome()
        .await;
    println!("  another account: {said}");
    assert_eq!(said, "refused 5, listed true, serving Some(5)");

    let _core = interface.join(Some(std::process::id())).await;
    channel::close(interface.opened.id).await;
}

/// This program once more, started by the scheduler. There is no standard input then,
/// so it finds the secret in a file, and leaves what it has to say in another.
#[cfg(windows)]
struct Task(PathBuf);

#[cfg(windows)]
impl Task {
    const NAME: &str = "MyntraLiveChannel";

    fn run(account: &str, what: &str, opened: &ChannelAddress) -> Self {
        let program = program_for_everybody();
        let file = program.with_extension("txt");
        std::fs::write(&file, &opened.secret).expect("the secret");
        let action = format!(
            "{} {what} {} {}",
            program.display(),
            opened.address,
            file.display()
        );
        let create = ["/create", "/f", "/tn", Self::NAME, "/sc", "once"];
        let when = ["/st", "23:59", "/ru", account, "/tr", &action];
        Self::schedule(&[&create[..], &when].concat());
        Self::schedule(&["/run", "/tn", Self::NAME]);
        Self(file.with_extension("out"))
    }

    fn schedule(arguments: &[&str]) {
        let output = Command::new("schtasks").args(arguments).output();
        let output = output.expect("the scheduler");
        assert!(output.status.success(), "{arguments:?} {output:?}");
    }

    async fn outcome(&self) -> String {
        let read = || std::fs::read_to_string(&self.0).unwrap_or_default();
        eventually("the other account has tried", || !read().is_empty()).await;
        read()
    }
}

#[cfg(windows)]
impl Drop for Task {
    fn drop(&mut self) {
        Self::schedule(&["/delete", "/f", "/tn", Self::NAME]);
        let _ = std::fs::remove_file(&self.0);
    }
}

/// The one that was built is in a folder that only this account may look into.
fn program_for_everybody() -> &'static Path {
    static PLACE: LazyLock<PathBuf> = LazyLock::new(|| {
        let place = if cfg!(unix) {
            PathBuf::from(format!("/tmp/myntra-stranger-{}", std::process::id()))
        } else {
            PathBuf::from(r"C:\Users\Public\myntra-stranger.exe")
        };
        std::fs::copy(this_program(), &place).expect("a copy of this program");
        place
    });
    &PLACE
}

async fn a_core_run_by_root() {
    let mut interface = open().await;
    #[cfg(unix)]
    let (pid, _core) = {
        let mut command = Command::new("sudo");
        command
            .arg("-n")
            .arg(program_for_everybody())
            .args(["--core", &interface.opened.address]);
        let (mut core, mut output) = Other::run(command);
        let mut input = core.0.stdin.take().expect("its input");
        writeln!(input, "{}", interface.opened.secret).expect("the secret");
        (line_of(&mut output), core)
    };
    #[cfg(windows)]
    let (pid, _core) = {
        let core = Task::run("SYSTEM", "--core", &interface.opened);
        (core.outcome().await, core)
    };
    let pid = pid.parse().expect("its process");
    channel::core_started(interface.opened.id, Some(pid));
    let connected = interface.expect(ChannelEventKind::Connected).await;
    assert_eq!(connected.pid, Some(pid));
    let message = interface.expect(ChannelEventKind::Message).await;
    assert_eq!(message.body.as_deref(), Some(&b"a core"[..]));
    channel::close(interface.opened.id).await;
}

async fn late_process() {
    let late = async {
        let mut interface = open().await;
        let _core = interface.let_in().await;
        sleep(Duration::from_secs(5)).await;
        assert!(interface.events.try_recv().is_err());
        channel::core_started(interface.opened.id, Some(std::process::id()));
        interface.expect(ChannelEventKind::Connected).await;
    };
    let never = async {
        let mut interface = open().await;
        let begin = Instant::now();
        let _core = interface.let_in().await;
        let closed = interface.expect(ChannelEventKind::Closed).await;
        let failure = closed.failure.expect("a failure");
        assert_eq!(failure.code, "channel.no-process-id");
        let waited = begin.elapsed().as_secs_f64();
        assert!((14.9..16.0).contains(&waited), "{waited}");
    };
    tokio::join!(late, never);
}

/// On Windows one of them is enough, since a pipe takes one at a time.
async fn silent_crowd() {
    for (count, soonest, latest) in if cfg!(unix) {
        [(3, 0.0, 0.5), (10, 2.9, 4.0)]
    } else {
        [(1, 2.9, 4.0), (1, 2.9, 4.0)]
    } {
        let mut interface = open().await;
        let begin = Instant::now();
        let mut crowd = Vec::new();
        for _ in 0..count {
            crowd.push(interface.call().await);
        }
        let _core = interface.join(Some(std::process::id())).await;
        let waited = begin.elapsed().as_secs_f64();
        println!("  behind {count} that say nothing the core waits {waited:.2} s");
        assert!((soonest..latest).contains(&waited));
        drop(crowd);
        channel::close(interface.opened.id).await;
    }
}

/// Half a gigabyte, of which the old transport took every byte.
async fn standing_still() {
    const LENGTH: usize = 1 << 20;
    const COUNT: usize = 512;
    let mut interface = open().await;
    let mut core = interface.join(Some(std::process::id())).await;
    let written = Arc::new(AtomicUsize::new(0));
    let before = resident();
    let writing = spawn_blocking({
        let written = written.clone();
        move || {
            let mut body = vec![7; LENGTH];
            for at in 0..COUNT {
                body[..8].copy_from_slice(&at.to_le_bytes());
                say(&mut core, &body).expect("a listener");
                written.store(at + 1, Ordering::SeqCst);
            }
        }
    });
    sleep(Duration::from_secs(5)).await;
    let (taken, during) = (written.load(Ordering::SeqCst), resident());
    println!("  after five seconds {taken} MB are taken, and {during} MB held, before {before} MB");
    assert!(taken <= 34);
    assert!(during < before + 64);
    for at in 0..COUNT {
        let message = interface.expect(ChannelEventKind::Message).await;
        let body = message.body.expect("a body");
        assert_eq!(body.len(), LENGTH);
        assert_eq!(body[..8], at.to_le_bytes());
        channel::consumed(interface.opened.id, LENGTH as u32);
    }
    writing.await.expect("no panic");
    interface.expect(ChannelEventKind::Closed).await;
}

/// In megabytes.
fn resident() -> usize {
    let pid = std::process::id().to_string();
    let output = if cfg!(unix) {
        Command::new("ps").args(["-o", "rss=", "-p", &pid]).output()
    } else {
        let question = format!("(Get-Process -Id {pid}).WorkingSet64 / 1KB");
        Command::new("powershell")
            .args(["-NoProfile", "-Command", &question])
            .output()
    };
    let said = String::from_utf8(output.expect("an answer").stdout).expect("text");
    said.trim().parse::<f64>().expect("a number") as usize >> 10
}

/// Counts how often any thread of this program gave way, which one that looks again and
/// again does all the time.
#[cfg(unix)]
async fn idle() {
    let naps = || {
        // SAFETY: numbers only, so all may be zero.
        let mut used: libc::rusage = unsafe { std::mem::zeroed() };
        // SAFETY: the pointer outlives the call.
        unsafe { libc::getrusage(libc::RUSAGE_SELF, &mut used) };
        used.ru_nvcsw
    };
    let mut interface = open().await;
    let _core = interface.join(Some(std::process::id())).await;
    sleep(Duration::from_secs(1)).await;
    let before = naps();
    sleep(Duration::from_secs(3)).await;
    let count = naps() - before;
    println!("  in three seconds it woke up {count} times");
    assert!(count <= 10);
    channel::close(interface.opened.id).await;
}

/// Writing to somebody who is gone must not end this program.
async fn leaving_in_between() {
    for _ in 0..50 {
        let mut interface = open().await;
        let id = interface.opened.id;
        // Gone before it is answered.
        for _ in 0..3 {
            let mut core = interface.call().await;
            say(&mut core, &[1; 16]).expect("a listener");
        }
        let core = interface.join(Some(std::process::id())).await;
        let sending = background::spawn(async move {
            while channel::send(id, vec![1; 100_000], false) != SendOutcome::Closed {
                tokio::task::yield_now().await;
            }
        });
        sleep(Duration::from_millis(2)).await;
        drop(core);
        let closed = interface.expect(ChannelEventKind::Closed).await;
        assert_eq!(closed.failure, None);
        timeout(Duration::from_secs(5), sending)
            .await
            .expect("in time")
            .expect("no panic");
    }
    // What is written to the Helper goes this way.
    #[cfg(unix)]
    {
        use tokio::io::AsyncWriteExt;
        let folder = tempfile::tempdir().expect("a folder");
        let address = folder.path().join("s");
        let listener = tokio::net::UnixListener::bind(&address).expect("a socket");
        let mut here = tokio::net::UnixStream::connect(&address).await;
        let here = here.as_mut().expect("a way in");
        drop(listener.accept().await);
        let error = here.write_all(b"x").await.expect_err("nobody is there");
        assert_eq!(error.kind(), io::ErrorKind::BrokenPipe);
    }
}
