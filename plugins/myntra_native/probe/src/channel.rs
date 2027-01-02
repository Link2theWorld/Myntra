//! Plays the core. The proofs are worked out here a second time, from the description
//! alone.

use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::Check;
use crate::stage::{Stage, eventually};

pub const CHECKS: &[Check] = &[
    ("the proofs here are right", known_answers),
    ("messages go both ways in no time", both_ways),
    ("16 MB do not hold up the interface", large_messages),
    (
        "an interface that stands still loses nothing",
        standing_still,
    ),
    ("the secret is nowhere to be found", secret_stays_secret),
    ("a killed interface leaves nothing", killed),
    ("the real core", real_core),
    ("a core that pauses for five minutes", long_pause),
];

const SECOND: Duration = Duration::from_secs(1);

fn known_answers() {
    assert_eq!(
        hex(&sha256(b"abc")),
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
    assert_eq!(
        hex(&hmac(b"Jefe", b"what do ya want for nothing?")),
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"
    );
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn hmac(key: &[u8], text: &[u8]) -> [u8; 32] {
    let pad = |with: u8| {
        let mut block = [with; 64];
        block
            .iter_mut()
            .zip(key)
            .for_each(|(byte, key)| *byte ^= key);
        block.to_vec()
    };
    let inner = sha256(&[pad(0x36), text.to_vec()].concat());
    sha256(&[pad(0x5c), inner.to_vec()].concat())
}

/// FIPS 180-4. The constants are the first bits of the roots of the first primes.
fn sha256(text: &[u8]) -> [u8; 32] {
    let primes: Vec<u32> = (2..312)
        .filter(|number| (2..*number).all(|by| number % by != 0))
        .collect();
    let bits = |root: f64| (root.fract() * 2f64.powi(32)) as u32;
    let constants: Vec<_> = primes
        .iter()
        .map(|prime| bits(f64::from(*prime).cbrt()))
        .collect();
    let mut state: Vec<_> = primes[..8]
        .iter()
        .map(|prime| bits(f64::from(*prime).sqrt()))
        .collect();

    let mut padded = text.to_vec();
    padded.push(0x80);
    padded.resize(padded.len().next_multiple_of(64), 0);
    if padded.len() - text.len() < 9 {
        padded.resize(padded.len() + 64, 0);
    }
    let end = padded.len() - 8;
    padded[end..].copy_from_slice(&(text.len() as u64 * 8).to_be_bytes());

    for block in padded.chunks(64) {
        let mut words: Vec<_> = block
            .chunks(4)
            .map(|word| u32::from_be_bytes([word[0], word[1], word[2], word[3]]))
            .collect();
        for at in 16..64 {
            let (a, b) = (words[at - 15], words[at - 2]);
            let low = a.rotate_right(7) ^ a.rotate_right(18) ^ (a >> 3);
            let high = b.rotate_right(17) ^ b.rotate_right(19) ^ (b >> 10);
            words.push(
                words[at - 16]
                    .wrapping_add(low)
                    .wrapping_add(words[at - 7])
                    .wrapping_add(high),
            );
        }
        let mut now = state.clone();
        for (word, constant) in words.iter().zip(&constants) {
            let (a, e) = (now[0], now[4]);
            let first = now[7]
                .wrapping_add(e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25))
                .wrapping_add((e & now[5]) ^ (!e & now[6]))
                .wrapping_add(*constant)
                .wrapping_add(*word);
            let second = (a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22))
                .wrapping_add((a & now[1]) ^ (a & now[2]) ^ (now[1] & now[2]));
            now.rotate_right(1);
            now[0] = first.wrapping_add(second);
            now[4] = now[4].wrapping_add(first);
        }
        for (total, word) in state.iter_mut().zip(now) {
            *total = total.wrapping_add(word);
        }
    }
    let mut hash = [0; 32];
    for (bytes, word) in hash.chunks_mut(4).zip(state) {
        bytes.copy_from_slice(&word.to_be_bytes());
    }
    hash
}

#[cfg(unix)]
type Line = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Line = std::fs::File;

fn connect(address: &str) -> io::Result<Line> {
    #[cfg(unix)]
    return Line::connect(address);
    #[cfg(windows)]
    Line::options().read(true).write(true).open(address)
}

struct Core(Line);

impl Core {
    fn join(opened: &Opened) -> io::Result<Self> {
        let mut core = Self(connect(&opened.address)?);
        let prove = |side: u8, a: &[u8], b: &[u8]| {
            let text = [b"concord-ipc/1", &[side][..], a, b].concat();
            hmac(opened.secret.as_bytes(), &text)
        };
        let mine = [9; 16];
        core.say(&mine)?;
        let said = core.hear()?;
        let (theirs, proof) = said.split_at(16);
        assert_eq!(proof, prove(2, &mine, theirs));
        core.say(&prove(1, &mine, theirs))?;
        Ok(core)
    }

    fn say(&mut self, body: &[u8]) -> io::Result<()> {
        self.0.write_all(&(body.len() as u32).to_le_bytes())?;
        self.0.write_all(body)
    }

    fn hear(&mut self) -> io::Result<Vec<u8>> {
        let mut head = [0; 4];
        self.0.read_exact(&mut head)?;
        let mut body = vec![0; u32::from_le_bytes(head) as usize];
        self.0.read_exact(&mut body)?;
        Ok(body)
    }

    /// Numbered from 0, so that the stage can tell whether one is missing.
    fn say_numbered(&mut self, count: u64, length: usize) -> io::Result<()> {
        let mut body = vec![7; length];
        (0..count).try_for_each(|at| {
            body[..8].copy_from_slice(&at.to_le_bytes());
            self.say(&body)
        })
    }
}

struct Opened {
    address: String,
    secret: String,
    folders: Vec<PathBuf>,
}

fn open(stage: &mut Stage) -> Opened {
    let opened = ask(stage, "open", &json!({}));
    let text = |value: &Value| value.as_str().expect("text").to_owned();
    let folders = opened["folders"].as_array().expect("folders");
    Opened {
        address: text(&opened["address"]),
        secret: text(&opened["secret"]),
        folders: folders.iter().map(|at| text(at).into()).collect(),
    }
}

fn ask(stage: &mut Stage, act: &str, order: &Value) -> Value {
    stage
        .ask(&format!("channel.{act} {order}"))
        .expect("the stage does it")
}

fn connected() -> (Stage, Opened, Core) {
    let mut stage = Stage::open(&[]);
    let opened = open(&mut stage);
    let core = Core::join(&opened).expect("a way in");
    let pid = std::process::id();
    ask(&mut stage, "coreStarted", &json!({ "pid": pid }));
    let connected = stage.event("channel.connected", SECOND * 5);
    assert_eq!(connected["pid"], pid);
    (stage, opened, core)
}

/// Waits until that many messages have come, each in its place.
fn expect_heard(stage: &mut Stage, count: u64) {
    let end = Instant::now() + SECOND * 60;
    loop {
        let heard = ask(stage, "heard", &json!({}));
        assert_eq!(heard["odd"], 0, "{heard}");
        if heard["count"] == count {
            return;
        }
        assert!(Instant::now() < end, "{heard} of {count}");
        thread::sleep(SECOND / 20);
    }
}

fn both_ways() {
    let (mut stage, _, mut core) = connected();
    for length in [200, 4 << 10, 50 << 10] {
        let echo = thread::spawn(move || {
            for _ in 0..1_000 {
                let message = core.hear().expect("a message");
                core.say(&message).expect("a listener");
            }
            core
        });
        let text = "x".repeat(length);
        let taken = ask(&mut stage, "ping", &json!({ "count": 1_000, "text": text }));
        println!("  {length} bytes to the core and back, in microseconds: {taken}");
        core = echo.join().expect("no panic");
    }
    let took = ask(&mut stage, "close", &json!({}));
    println!("  closing takes {took} microseconds");
    assert!(took.as_u64().expect("a number") < 100_000);
    assert!(core.hear().is_err());
    assert_eq!(stage.event("channel.closed", SECOND)["why"], Value::Null);
}

/// Flutter looks at what has come once a millisecond on Linux, so a short message is
/// what to compare with.
fn large_messages() {
    let (mut stage, _, mut core) = connected();
    let mut stalls = |from: u64, length: usize| {
        ask(&mut stage, "watch", &json!({}));
        for at in from..from + 20 {
            let mut body = vec![7; length];
            body[..8].copy_from_slice(&at.to_le_bytes());
            core.say(&body).expect("a listener");
            thread::sleep(SECOND / 20);
        }
        expect_heard(&mut stage, from + 20);
        let stalls = ask(&mut stage, "stalls", &json!({}));
        let mut stalls: Vec<_> = stalls
            .as_array()
            .expect("a list")
            .iter()
            .filter_map(Value::as_u64)
            .collect();
        stalls.sort_unstable();
        println!("  {length} bytes hold up the interface for these microseconds: {stalls:?}");
        stalls[stalls.len() / 2]
    };
    let short = stalls(0, 100);
    let long = stalls(20, 16 << 20);
    assert!(long < short + 1_000);
}

fn standing_still() {
    const COUNT: u64 = 512;
    let (mut stage, _, mut core) = connected();
    let pid = stage.pid();
    let before = settled(pid);
    let writing = thread::spawn(move || {
        core.say_numbered(COUNT, 1 << 20).expect("a listener");
        core
    });
    let watching = thread::spawn(move || {
        let end = Instant::now() + SECOND * 5;
        let mut most = 0;
        while Instant::now() < end {
            most = most.max(resident(pid));
            thread::sleep(SECOND / 10);
        }
        most
    });
    ask(&mut stage, "standStill", &json!({ "milliseconds": 5_000 }));
    let most = watching.join().expect("no panic");
    println!("  {before} MB before, and at most {most} MB while standing still");
    let core = writing.join().expect("no panic");
    expect_heard(&mut stage, COUNT);
    println!("  {} MB in the end", resident(pid));
    assert!(most < before + 64);
    drop(core);
    stage.event("channel.closed", SECOND);
}

/// A program that has just started still grows by itself.
fn settled(pid: u32) -> u64 {
    let mut last = resident(pid);
    loop {
        thread::sleep(SECOND);
        let now = resident(pid);
        if now <= last + 1 {
            return now;
        }
        last = now;
    }
}

/// In megabytes.
fn resident(pid: u32) -> u64 {
    let output = if cfg!(windows) {
        let question = format!("(Get-Process -Id {pid}).WorkingSet64 / 1KB");
        powershell(&question)
    } else {
        said_by(Command::new("ps").args(["-o", "rss=", "-p", &pid.to_string()]))
    };
    output.trim().parse::<f64>().expect("a number") as u64 >> 10
}

fn powershell(question: &str) -> String {
    said_by(Command::new("powershell").args(["-NoProfile", "-Command", question]))
}

fn said_by(command: &mut Command) -> String {
    let output = command.output().expect("an answer");
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn secret_stays_secret() {
    let (stage, opened, _core) = connected();
    let pid = stage.pid();
    let started_with = if cfg!(target_os = "linux") {
        ["cmdline", "environ"]
            .map(|what| std::fs::read(format!("/proc/{pid}/{what}")).expect("a file"))
            .map(|bytes| String::from_utf8_lossy(&bytes).into_owned())
            .concat()
    } else if cfg!(windows) {
        powershell(&format!(
            "(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CommandLine"
        ))
    } else {
        said_by(Command::new("ps").args(["-Eww", "-o", "command=", "-p", &pid.to_string()]))
    };
    assert!(started_with.contains("myntra_stage"), "{started_with}");
    assert!(!started_with.contains(&opened.secret));
    for folder in &opened.folders {
        assert_not_in(folder, &opened.secret);
    }
    crash(stage, &opened.secret);
}

fn assert_not_in(place: &Path, secret: &str) {
    if let Ok(folder) = std::fs::read_dir(place) {
        for entry in folder.flatten() {
            assert_not_in(&entry.path(), secret);
        }
    } else if let Ok(bytes) = std::fs::read(place) {
        let is_there = bytes
            .windows(secret.len())
            .any(|piece| piece == secret.as_bytes());
        assert!(!is_there, "{}", place.display());
    }
}

/// Only a Mac writes a report by itself, and the computers that run this are often set up
/// not to.
#[cfg(target_os = "macos")]
fn crash(stage: Stage, secret: &str) {
    let home = PathBuf::from(std::env::var_os("HOME").expect("a home"));
    let reports = home.join("Library/Logs/DiagnosticReports");
    let is_there = || {
        std::fs::read_dir(&reports).is_ok_and(|files| {
            files.flatten().any(|file| {
                let name = file.file_name();
                name.to_string_lossy().starts_with("myntra_stage")
            })
        })
    };
    // SAFETY: a signal to the program this one has started.
    unsafe { libc::kill(stage.pid() as i32, libc::SIGABRT) };
    let end = Instant::now() + SECOND * 30;
    while !is_there() && Instant::now() < end {
        thread::sleep(SECOND / 2);
    }
    thread::sleep(SECOND);
    let count = std::fs::read_dir(&reports).map_or(0, Iterator::count);
    println!(
        "  {count} crash reports, one of them of the stage: {}",
        is_there()
    );
    assert_not_in(&reports, secret);
}

#[cfg(not(target_os = "macos"))]
fn crash(_: Stage, _: &str) {}

fn killed() {
    let (stage, opened, mut core) = connected();
    let (mut other, kept, mut other_core) = connected();
    let (waiting, left) = {
        let mut stage = Stage::open(&[]);
        let opened = open(&mut stage);
        (stage, opened)
    };
    drop(waiting);
    let begin = Instant::now();
    drop(stage);
    assert!(core.hear().is_err());
    println!("  the core notices after {:?}", begin.elapsed());
    assert!(begin.elapsed() < SECOND);

    let mut next = Stage::open(&[]);
    let ours = open(&mut next);
    if cfg!(unix) {
        for gone in [&opened, &left] {
            eventually("what was left is gone", || {
                !Path::new(&gone.address).exists()
            });
        }
        assert!(Path::new(&ours.address).exists());
        assert!(!Path::new(&kept.address).exists(), "removed once connected");
    }
    other_core.say_numbered(3, 100).expect("still there");
    expect_heard(&mut other, 3);
}

/// The path of Mynthe is in MYNTHE.
fn real_core() {
    let program = std::env::var_os("MYNTHE").expect("MYNTHE is the path of the core");
    let run = |stage: &mut Stage| -> Child {
        let opened = open(stage);
        let mut core = Command::new(&program)
            .arg(&opened.address)
            .stdin(Stdio::piped())
            .spawn()
            .expect("the core starts");
        let mut input = core.stdin.take().expect("its input");
        writeln!(input, "{}", opened.secret).expect("it reads the secret");
        ask(stage, "coreStarted", &json!({ "pid": core.id() }));
        let connected = stage.event("channel.connected", SECOND * 10);
        assert_eq!(connected["pid"], core.id());
        core
    };
    let request = |stage: &mut Stage, method: &str, params: Value| {
        let text = json!({"jsonrpc": "2.0", "id": 1, "method": method, "params": params});
        let reply = ask(stage, "request", &json!({ "text": text.to_string() }));
        serde_json::from_str::<Value>(reply.as_str().expect("text")).expect("JSON")
    };

    let mut stage = Stage::open(&[]);
    let mut core = run(&mut stage);
    let hello = request(
        &mut stage,
        "core.hello",
        json!({"protocol": {"min": 1, "max": 1}, "client": {"name": "Myntra", "version": "stage"}}),
    );
    let server = &hello["result"]["server"];
    println!("  {server}, {}", hello["result"]["limits"]);
    assert!(hello["result"]["methods"].is_array(), "{hello}");
    let stats = json!({"jsonrpc": "2.0", "id": 1, "method": "core.stats", "params": {}});
    let order = json!({ "count": 1_000, "text": stats.to_string() });
    let taken = ask(&mut stage, "ping", &order);
    println!("  asking it for its memory, in microseconds: {taken}");
    ask(&mut stage, "close", &json!({}));
    expect_to_leave(&mut core);

    let mut core = run(&mut stage);
    drop(stage);
    expect_to_leave(&mut core);
}

fn expect_to_leave(core: &mut Child) {
    let begin = Instant::now();
    while core.try_wait().expect("its state").is_none() {
        if begin.elapsed() > SECOND {
            let _ = core.kill();
            panic!("the core stays");
        }
        thread::sleep(SECOND / 100);
    }
    println!("  the core leaves after {:?}", begin.elapsed());
}

fn long_pause() {
    let (mut stage, _, mut core) = connected();
    let filled = ask(&mut stage, "fill", &json!({ "bytes": 1 << 20 }));
    println!("  before the pause: {filled}");
    assert_eq!(filled["then"], "busy");
    assert_eq!(filled["urgent"], "accepted");
    thread::sleep(SECOND * 300);
    let count = filled["accepted"].as_u64().expect("a number");
    for at in 0..count {
        let message = core.hear().expect("still connected");
        assert_eq!(message.len(), 1 << 20);
        assert_eq!(message[..8], at.to_le_bytes());
    }
    assert_eq!(core.hear().expect("the last one").len(), 8);
    core.say_numbered(1, 100).expect("still there");
    expect_heard(&mut stage, 1);
}
