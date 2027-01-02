//! Changes the real network, and looks with the tools of the system and not with what
//! is being tested. On Linux that is a network of its own.

mod support;

#[cfg(target_os = "linux")]
#[path = "live_network/linux.rs"]
mod lab;
#[cfg(target_os = "macos")]
#[path = "live_network/macos.rs"]
mod lab;
#[cfg(windows)]
#[path = "live_network/windows.rs"]
mod lab;

use std::collections::BTreeSet;
use std::net::{IpAddr, UdpSocket};
use std::process::Command;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, TryRecvError, channel};
use std::thread;
use std::time::{Duration, Instant};

use myntra_native::api::network::{NetworkCause, NetworkMoment, NetworkPhase};
use myntra_native::base::background::blocking;
use myntra_native::network;

use support::Check;

/// Nothing more is coming by then.
const SILENCE: Duration = Duration::from_millis(1500);
const PATIENCE: Duration = Duration::from_secs(10);
/// How soon the Core has to hear of another way out.
const PROMPT: Duration = Duration::from_millis(100);

const NOTHING: Check = ("nothing happens", || Box::pin(patiently(nothing_happens)));

/// `NETWORK_QUIET` is how many minutes it stays quiet for, and nothing else is checked.
fn main() {
    #[cfg(target_os = "macos")]
    if lab::is_the_tunnel() {
        return;
    }
    if std::env::args().any(|argument| argument == "--ignored")
        && std::env::var_os("GITHUB_ACTIONS").is_some()
    {
        lab::prepare();
    }
    let minutes = std::env::var("NETWORK_QUIET").ok();
    support::live(match minutes.and_then(|minutes| minutes.parse().ok()) {
        Some(minutes) => vec![NOTHING; minutes].leak(),
        None => lab::CHECKS,
    });
}

/// A check may wait as long as it likes, away from the threads that it is looking at.
async fn patiently(check: impl FnOnce() + Send + 'static) {
    let done = blocking(move || {
        check();
        Ok(())
    });
    done.await.expect("the check");
}

type Told = (Instant, NetworkMoment);

struct Ear(Receiver<Told>);

/// One change, from the first word to the last.
#[derive(Debug)]
struct Change {
    causes: BTreeSet<NetworkCause>,
    online: bool,
    other_vpn: bool,
    /// Since the system sends packets another way, or else since it was told to.
    first: Duration,
    last: Duration,
}

impl Ear {
    /// Takes over from the one before, and gets how it is now and not a change.
    fn listen() -> Self {
        let (sender, told) = channel();
        network::listen(move |moment| sender.send((Instant::now(), moment)).is_ok());
        let (_, now) = told.recv_timeout(PATIENCE).expect("how it is now");
        assert_eq!(now.phase, NetworkPhase::Baseline);
        assert_eq!(now.causes, []);
        // Until what the last check left is over.
        while told.recv_timeout(SILENCE).is_ok() {}
        Self(told)
    }

    fn change(&self, name: &str, act: impl FnOnce()) -> Change {
        let (sent, told) = self.hear(act);
        let phases: Vec<_> = told.iter().map(|(_, moment)| moment.phase).collect();
        assert!(
            matches!(
                phases[..],
                [NetworkPhase::Changed, .., NetworkPhase::Settled]
            ),
            "{name}: {told:?}"
        );
        let settled = phases
            .iter()
            .filter(|phase| **phase == NetworkPhase::Settled);
        assert_eq!(settled.count(), 1, "{name}: {told:?}");
        let (first, last) = (&told[0], &told[told.len() - 1]);
        let change = Change {
            causes: last.1.causes.iter().copied().collect(),
            online: last.1.online,
            other_vpn: last.1.other_vpn,
            first: first.0.saturating_duration_since(sent),
            last: last.0.saturating_duration_since(sent),
        };
        println!(
            "  {name}: {:?}, told after {:.1?}, over after {:.1?}",
            change.causes, change.first, change.last
        );
        change
    }

    fn silence(&self, name: &str, act: impl FnOnce()) {
        let (_, told) = self.hear(act);
        assert!(told.is_empty(), "{name}: {told:?}");
        println!("  {name}: nothing");
    }

    /// What is told until it is quiet, and when the system had done it.
    fn hear(&self, act: impl FnOnce()) -> (Instant, Vec<Told>) {
        let is_over = AtomicBool::new(false);
        let before = way_out();
        thread::scope(|scope| {
            let _ends_with_this = Ends(&is_over);
            let watching = scope.spawn(|| {
                while !is_over.load(Ordering::SeqCst) {
                    if way_out() != before {
                        return Some(Instant::now());
                    }
                    thread::sleep(Duration::from_millis(1));
                }
                None
            });
            act();
            let acted = Instant::now();
            let mut told = Vec::new();
            loop {
                match self.0.recv_timeout(SILENCE) {
                    Ok(moment) => told.push(moment),
                    Err(RecvTimeoutError::Timeout) => break,
                    Err(RecvTimeoutError::Disconnected) => panic!("somebody else listens"),
                }
            }
            is_over.store(true, Ordering::SeqCst);
            let moved = watching.join().expect("the watch over the way out");
            (moved.unwrap_or(acted), told)
        })
    }
}

/// Also when a check fails, or the scope would wait for the thread for good.
struct Ends<'a>(&'a AtomicBool);

impl Drop for Ends<'_> {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

impl Change {
    fn is(&self, causes: &[NetworkCause]) -> &Self {
        let causes = causes.iter().copied().collect::<BTreeSet<_>>();
        assert_eq!(self.causes, causes);
        self
    }

    fn has(&self, cause: NetworkCause) -> &Self {
        assert!(self.causes.contains(&cause), "{:?}", self.causes);
        self
    }

    fn online(&self, online: bool) -> &Self {
        assert_eq!(self.online, online);
        self
    }

    fn other_vpn(&self, other_vpn: bool) -> &Self {
        assert_eq!(self.other_vpn, other_vpn);
        self
    }

    fn is_prompt(&self) -> &Self {
        assert!(self.first <= PROMPT, "told after {:?}", self.first);
        assert!(self.last <= Duration::from_millis(1100), "{:?}", self.last);
        self
    }
}

/// The address that packets to the internet would have. None are sent.
fn way_out() -> Option<IpAddr> {
    let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect("65.0.0.1:9").ok()?;
    Some(socket.local_addr().ok()?.ip())
}

fn run(program: &str, arguments: &[&str]) -> String {
    let output = Command::new(program)
        .args(arguments)
        .output()
        .expect("the tool starts");
    assert!(
        output.status.success(),
        "{program} {arguments:?}: {}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8_lossy(&output.stdout).into_owned()
}

/// All of the time that this process has had a processor.
#[cfg(windows)]
use lab::busy;
#[cfg(unix)]
fn busy() -> Duration {
    // SAFETY: a structure of numbers may be all zeros.
    let mut usage: libc::rusage = unsafe { std::mem::zeroed() };
    // SAFETY: the structure outlives the call.
    unsafe { libc::getrusage(libc::RUSAGE_SELF, &mut usage) };
    let of = |time: libc::timeval| {
        Duration::new(time.tv_sec as u64, 0) + Duration::from_micros(time.tv_usec as u64)
    };
    of(usage.ru_utime) + of(usage.ru_stime)
}

fn nothing_happens() {
    let ear = Ear::listen();
    let before = busy();
    let told = ear.0.recv_timeout(Duration::from_secs(60));
    let busy = busy() - before;
    println!("  a minute of it took {busy:?} of a processor");
    assert!(told.is_err(), "{told:?}");
    assert!(busy < Duration::from_millis(60), "{busy:?}");
    static LAST: OnceLock<u32> = OnceLock::new();
    let sequence = network_sequence();
    assert_eq!(
        *LAST.get_or_init(|| sequence),
        sequence,
        "missed in between"
    );
}

fn network_sequence() -> u32 {
    let (sender, told) = channel();
    network::listen(move |moment| sender.send(moment).is_ok());
    told.recv_timeout(PATIENCE).expect("how it is now").sequence
}

fn how_it_is_comes_first() {
    let first = Ear::listen();
    let again = Ear::listen();
    assert!(
        matches!(first.0.try_recv(), Err(TryRecvError::Disconnected)),
        "the last one to listen takes over"
    );
    again.silence("listening again", || {});
}
