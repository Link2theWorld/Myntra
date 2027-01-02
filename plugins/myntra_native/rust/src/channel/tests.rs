//! The whole channel over real sockets and pipes, with a core played by the tests.

use std::io::{self, Read, Write};
use std::time::{Duration, Instant};

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};
use tokio::time::{sleep, timeout};

use super::line::tests::{introduce, listen as hear, say};
use super::rules::{MOST_IN, MOST_OUT, MOST_UNREAD, MOST_UNSENT, Side};
use super::*;
use crate::base::{edition, journal};

#[cfg(unix)]
type End = tokio::net::UnixStream;
#[cfg(windows)]
type End = tokio::net::windows::named_pipe::NamedPipeClient;

#[cfg(unix)]
async fn call(address: &str) -> io::Result<End> {
    End::connect(address).await
}

/// As the core does: a pipe that is busy with somebody else is tried again.
#[cfg(windows)]
async fn call(address: &str) -> io::Result<End> {
    const PIPE_BUSY: i32 = 231;
    loop {
        match tokio::net::windows::named_pipe::ClientOptions::new().open(address) {
            Err(error) if error.raw_os_error() == Some(PIPE_BUSY) => {
                sleep(Duration::from_millis(5)).await;
            }
            done => return done,
        }
    }
}

struct Interface {
    opened: ChannelAddress,
    events: tokio::sync::Mutex<UnboundedReceiver<ChannelEvent>>,
}

/// Reads as fast as the core writes, unless it is told to `hold`.
async fn interface(hold: bool) -> Interface {
    let _ = edition::choose("stage");
    let opened = open().await.expect("a channel");
    let (into, events) = unbounded_channel();
    let id = opened.id;
    listen(id, move |event| {
        if let (false, Some(body)) = (hold, &event.body) {
            consumed(id, body.len() as u32);
        }
        into.send(event).is_ok()
    });
    Interface {
        opened,
        events: tokio::sync::Mutex::new(events),
    }
}

impl Interface {
    async fn next(&self) -> ChannelEvent {
        self.events.lock().await.recv().await.expect("an event")
    }

    async fn message(&self) -> Vec<u8> {
        let event = self.next().await;
        assert_eq!(event.kind, ChannelEventKind::Message);
        event.body.expect("a message")
    }

    async fn end(&self) -> Option<String> {
        let event = self.next().await;
        assert_eq!(event.kind, ChannelEventKind::Closed);
        let after = self.events.lock().await.recv().await;
        assert!(after.is_none(), "nothing comes after the end");
        event.failure.map(|failure| failure.code)
    }

    fn send(&self, body: Vec<u8>) -> SendOutcome {
        send(self.opened.id, body, false)
    }

    async fn join(&self) -> End {
        let mut core = call(&self.opened.address).await.expect("a way in");
        introduce(&mut core, &self.opened.secret).await.unwrap();
        core_started(self.opened.id, Some(std::process::id()));
        let event = self.next().await;
        assert_eq!(event.kind, ChannelEventKind::Connected);
        assert_eq!(event.pid, Some(std::process::id()));
        assert_eq!(event.connection, self.opened.id);
        core
    }

    fn is_gone(&self) -> bool {
        #[cfg(unix)]
        return !std::path::Path::new(&self.opened.address).exists();
        #[cfg(windows)]
        return tokio::net::windows::named_pipe::ClientOptions::new()
            .open(&self.opened.address)
            .is_err_and(|error| error.kind() == io::ErrorKind::NotFound);
    }

    async fn close(&self) {
        let begin = Instant::now();
        close(self.opened.id).await;
        self.expect_gone(begin).await;
        assert!(find(self.opened.id).is_none());
    }

    /// Within a tenth of a second nothing of it may be left.
    async fn expect_gone(&self, begin: Instant) {
        while !self.is_gone() {
            sleep(Duration::from_millis(1)).await;
            assert!(begin.elapsed() < Duration::from_millis(100));
        }
        assert!(begin.elapsed() < Duration::from_millis(100));
    }
}

/// On the threads the real program has, and with a limit for what would hang.
fn run(test: impl Future<Output = ()> + Send + 'static) {
    background::block_on(async {
        timeout(Duration::from_secs(60), background::spawn(test))
            .await
            .expect("in time")
            .expect("no panic");
    });
}

fn pattern(length: usize, seed: usize) -> Vec<u8> {
    (0..length).map(|at| (at * 7 + seed) as u8).collect()
}

#[test]
fn messages_go_both_ways_whole_and_in_order() {
    run(async {
        let interface = interface(false).await;
        let mut core = interface.join().await;
        for at in 0..200 {
            say(&mut core, format!("message {at}").as_bytes())
                .await
                .unwrap();
        }
        for at in 0..200 {
            assert_eq!(
                interface.message().await,
                format!("message {at}").as_bytes()
            );
            let sent = interface.send(format!("answer {at}").into_bytes());
            assert_eq!(sent, SendOutcome::Accepted);
        }
        for at in 0..200 {
            let heard = hear(&mut core).await.unwrap();
            assert_eq!(heard, format!("answer {at}").as_bytes());
        }
        for length in [4 << 20, 16 << 20, MOST_IN] {
            let body = pattern(length, 3);
            let back = async {
                assert_eq!(interface.send(body.clone()), SendOutcome::Accepted);
                hear(&mut core).await.unwrap()
            };
            assert!(back.await == body);
            say(&mut core, &body).await.unwrap();
            assert!(interface.message().await == body);
        }
        assert_eq!(interface.send(vec![0; MOST_OUT + 1]), SendOutcome::TooLarge);
        drop(core);
        assert_eq!(interface.end().await, None);
        assert_eq!(interface.send(vec![1]), SendOutcome::Closed);
    });
}

#[test]
fn a_length_nobody_may_send_ends_the_channel_and_says_why() {
    run(async {
        for length in [0, MOST_IN as u32 + 1, u32::MAX] {
            let interface = interface(false).await;
            let mut core = interface.join().await;
            say(&mut core, b"whole").await.unwrap();
            core.write_all(&length.to_le_bytes()).await.unwrap();
            assert_eq!(interface.message().await, b"whole");
            assert_eq!(interface.end().await.as_deref(), Some("channel.bad-length"));
            assert!(core.read(&mut [0; 1]).await.is_ok_and(|read| read == 0));
        }
    });
}

#[test]
fn half_a_message_is_dropped_with_the_core() {
    run(async {
        let interface = interface(false).await;
        let mut core = interface.join().await;
        say(&mut core, b"whole").await.unwrap();
        core.write_all(&[200, 0, 0, 0, 1, 2, 3]).await.unwrap();
        drop(core);
        assert_eq!(interface.message().await, b"whole");
        assert_eq!(interface.end().await, None);
    });
}

/// Somebody who knows nothing comes first, in each of the ways there are. On Windows
/// the core has to wait until they are sent away.
#[test]
fn a_stranger_that_comes_first_does_not_stop_the_core() {
    run(async {
        let heard = log_lines();
        let begin = Instant::now();
        let interface = interface(false).await;
        let silent = call(&interface.opened.address).await.unwrap();
        let mut rude = call(&interface.opened.address).await.unwrap();
        let _ = rude.write_all(b"GET / HTTP/1.1\r\n\r\n").await;
        let mut wrong = call(&interface.opened.address).await.unwrap();
        say(&mut wrong, &[1; 16]).await.unwrap();
        hear(&mut wrong).await.unwrap();
        say(&mut wrong, &[2; 32]).await.unwrap();
        drop(call(&interface.opened.address).await.unwrap());
        let _core = interface.join().await;
        if cfg!(unix) {
            assert!(begin.elapsed() < Duration::from_secs(1));
        }
        interface.close().await;
        assert_eq!(interface.end().await, None);
        drop((silent, rude, wrong));
        let heard = locked(&heard);
        assert!(heard.iter().any(|line| line.contains("the secret")));
        assert!(
            !heard
                .iter()
                .any(|line| line.contains(&interface.opened.secret))
        );
    });
}

fn log_lines() -> Arc<Mutex<Vec<String>>> {
    journal::install();
    let heard = Arc::new(Mutex::new(Vec::new()));
    let into = heard.clone();
    journal::listen(move |line| {
        locked(&into).push(line.text);
        true
    });
    heard
}

#[test]
fn another_process_with_the_secret_fails_the_start() {
    run(async {
        let interface = interface(false).await;
        core_started(interface.opened.id, Some(std::process::id() + 1));
        let mut thief = call(&interface.opened.address).await.unwrap();
        introduce(&mut thief, &interface.opened.secret)
            .await
            .unwrap();
        assert_eq!(
            interface.end().await.as_deref(),
            Some("channel.wrong-process")
        );
        interface.expect_gone(Instant::now()).await;
    });
}

#[test]
fn one_core_gets_in_and_its_secret_is_used_up() {
    run(async {
        let interface = interface(false).await;
        let _core = interface.join().await;
        #[cfg(unix)]
        assert!(call(&interface.opened.address).await.is_err());
        #[cfg(windows)]
        assert!(
            timeout(Duration::from_millis(200), call(&interface.opened.address))
                .await
                .is_err()
        );
    });
}

/// The core is held up as long as the interface does nothing, and nothing is lost.
#[test]
fn a_busy_interface_holds_the_core_up() {
    run(async {
        const LENGTH: usize = 1 << 20;
        const COUNT: usize = 256;
        let interface = interface(true).await;
        let mut core = interface.join().await;
        let written = Arc::new(AtomicU32::new(0));
        let writing = background::spawn({
            let written = written.clone();
            async move {
                for at in 0..COUNT {
                    say(&mut core, &pattern(LENGTH, at)).await.unwrap();
                    written.fetch_add(1, Ordering::SeqCst);
                }
                core
            }
        });
        let mut taken = 0;
        loop {
            sleep(Duration::from_millis(300)).await;
            match written.load(Ordering::SeqCst) as usize * LENGTH {
                same if same == taken && taken > 0 => break,
                more => taken = more,
            }
        }
        assert!(taken.abs_diff(MOST_UNREAD) <= 2 * LENGTH, "{taken}");
        for at in 0..COUNT {
            assert!(
                interface.message().await == pattern(LENGTH, at),
                "message {at}"
            );
            consumed(interface.opened.id, LENGTH as u32);
        }
        drop(writing.await.unwrap());
        assert_eq!(interface.end().await, None);
    });
}

/// What was whole when the core left is read before the end is told, however late.
#[test]
fn the_end_waits_for_what_came_before_it() {
    run(async {
        let interface = interface(true).await;
        let mut core = interface.join().await;
        let length = MOST_UNREAD;
        say(&mut core, &pattern(length, 1)).await.unwrap();
        let writing = background::spawn(async move {
            say(&mut core, &pattern(5000, 2)).await.unwrap();
        });
        assert!(interface.message().await == pattern(length, 1));
        sleep(Duration::from_millis(200)).await;
        assert!(interface.events.lock().await.try_recv().is_err());
        consumed(interface.opened.id, length as u32);
        assert!(interface.message().await == pattern(5000, 2));
        assert_eq!(interface.end().await, None);
        writing.await.unwrap();
    });
}

/// Like a computer that sleeps: there is no time limit on writing.
#[test]
fn a_core_that_stops_reading_gets_everything_later() {
    run(async {
        let interface = interface(false).await;
        let mut core = interface.join().await;
        assert_eq!(interface.send(pattern(20 << 20, 1)), SendOutcome::Accepted);
        sleep(Duration::from_millis(300)).await;
        let mut given = 1;
        loop {
            match interface.send(pattern(1 << 20, 0)) {
                SendOutcome::Accepted => given += 1,
                outcome => break assert_eq!(outcome, SendOutcome::Busy),
            }
        }
        assert_eq!(given, 1 + MOST_UNSENT / (1 << 20));
        let urgent = send(interface.opened.id, b"credit".to_vec(), true);
        assert_eq!(urgent, SendOutcome::Accepted);
        sleep(Duration::from_secs(2)).await;

        assert!(hear(&mut core).await.unwrap() == pattern(20 << 20, 1));
        for _ in 1..given {
            assert!(hear(&mut core).await.unwrap() == pattern(1 << 20, 0));
        }
        assert_eq!(hear(&mut core).await.unwrap(), b"credit");
        assert_eq!(interface.send(vec![1]), SendOutcome::Accepted);
    });
}

#[test]
fn hanging_up_takes_a_moment_whenever_it_happens() {
    run(async {
        let idle = interface(false).await;
        idle.close().await;
        idle.close().await;
        assert_eq!(idle.end().await, None);

        let being_greeted = interface(false).await;
        let mut core = call(&being_greeted.opened.address).await.unwrap();
        say(&mut core, &[1; 16]).await.unwrap();
        hear(&mut core).await.unwrap();
        being_greeted.close().await;
        assert!(hear(&mut core).await.is_err());

        let connected = interface(false).await;
        let mut core = connected.join().await;
        connected.close().await;
        assert!(hear(&mut core).await.is_err());
        assert_eq!(connected.end().await, None);

        let stuck = interface(true).await;
        let mut core = stuck.join().await;
        stuck.send(vec![1; 30 << 20]);
        say(&mut core, &vec![1; 1 << 20]).await.unwrap();
        tokio::join!(stuck.close(), stuck.close());
        assert!(hear(&mut core).await.is_err());

        close(u32::MAX).await;
    });
}

#[test]
fn what_happened_before_anybody_listened_is_told() {
    run(async {
        let _ = edition::choose("stage");
        let opened = open().await.unwrap();
        let mut core = call(&opened.address).await.unwrap();
        introduce(&mut core, &opened.secret).await.unwrap();
        core_started(opened.id, None);
        say(&mut core, b"one").await.unwrap();
        drop(core);
        sleep(Duration::from_millis(100)).await;
        let (into, mut events) = unbounded_channel();
        listen(opened.id, move |event| into.send(event.kind).is_ok());
        let mut heard = Vec::new();
        while let Some(kind) = events.recv().await {
            heard.push(kind);
        }
        assert_eq!(
            heard,
            [
                ChannelEventKind::Connected,
                ChannelEventKind::Message,
                ChannelEventKind::Closed
            ]
        );
        assert!(find(opened.id).is_none());
    });
}

/// A hot restart, or the interface gone: the core notices and leaves.
#[test]
fn an_interface_that_no_longer_listens_hangs_up() {
    run(async {
        let _ = edition::choose("stage");
        let opened = open().await.unwrap();
        listen(opened.id, |event| event.kind == ChannelEventKind::Connected);
        let mut core = call(&opened.address).await.unwrap();
        introduce(&mut core, &opened.secret).await.unwrap();
        core_started(opened.id, None);
        say(&mut core, b"anybody there").await.unwrap();
        assert!(
            timeout(Duration::from_secs(5), hear(&mut core))
                .await
                .unwrap()
                .is_err()
        );
    });
}

/// Looking at a profile opens a channel of its own while the core is running.
#[test]
fn many_channels_do_not_get_into_each_others_way() {
    run(async {
        let running = interface(false).await;
        let mut core = running.join().await;
        let checks: Vec<_> = (0..20_u8)
            .map(|at| {
                background::spawn(async move {
                    let check = interface(false).await;
                    let mut core = check.join().await;
                    check.send(vec![at; 9]);
                    assert_eq!(hear(&mut core).await.unwrap(), [at; 9]);
                    say(&mut core, &[at; 3]).await.unwrap();
                    assert_eq!(check.message().await, [at; 3]);
                    check.close().await;
                    check.opened.id
                })
            })
            .collect();
        let mut ids = Vec::new();
        for check in checks {
            ids.push(check.await.unwrap());
            running.send(b"still there".to_vec());
            assert_eq!(hear(&mut core).await.unwrap(), b"still there");
        }
        ids.sort_unstable();
        ids.dedup();
        assert_eq!(ids.len(), 20);
    });
}

#[test]
fn a_large_message_is_filled_in_place() {
    run(async {
        let interface = interface(false).await;
        let id = interface.opened.id;
        assert_eq!(room(id, 20_000), Err(SendOutcome::Closed));
        let mut core = interface.join().await;
        assert_eq!(room(id, MOST_OUT as u32 + 1), Err(SendOutcome::TooLarge));

        let address = room(id, 20_000).unwrap();
        let body = pattern(20_000, 5);
        fill(address, &body);
        let sent = send_filled(id, address, 20_000, false);
        assert_eq!(sent, SendOutcome::Accepted);
        assert_eq!(hear(&mut core).await.unwrap(), body);
        let again = send_filled(id, address, 20_000, false);
        assert_eq!(again, SendOutcome::Closed, "it was returned already");
        assert_eq!(send_filled(id, 8, 20_000, false), SendOutcome::Closed);

        let address = room(id, 20_000).unwrap();
        interface.close().await;
        fill(address, &body);
        let late = send_filled(id, address, 20_000, false);
        assert_eq!(late, SendOutcome::Closed);
        assert!(!locked(&ROOMS).contains_key(&address));
    });
}

fn fill(address: i64, body: &[u8]) {
    // SAFETY: as the interface does, in room of that length that it has not returned.
    unsafe { std::ptr::copy_nonoverlapping(body.as_ptr(), address as *mut u8, body.len()) };
}

/// A core that does nothing in between, so that what is measured is this side.
struct BareCore {
    #[cfg(unix)]
    line: std::os::unix::net::UnixStream,
    #[cfg(windows)]
    line: std::fs::File,
}

impl BareCore {
    fn join(opened: &ChannelAddress) -> Self {
        #[cfg(unix)]
        let line = std::os::unix::net::UnixStream::connect(&opened.address).unwrap();
        #[cfg(windows)]
        let line = std::fs::File::options()
            .read(true)
            .write(true)
            .open(&opened.address)
            .unwrap();
        let mut core = Self { line };
        let mine = [1; 16];
        core.say(&[&[16, 0, 0, 0], &mine[..]].concat());
        let said = core.hear();
        let secret = Secret::known(&opened.secret);
        let proof = secret.prove(Side::Core, &mine, said[..16].try_into().unwrap());
        core.say(&[&[32, 0, 0, 0], &proof[..]].concat());
        core_started(opened.id, Some(std::process::id()));
        core
    }

    fn say(&mut self, bytes: &[u8]) {
        self.line.write_all(bytes).unwrap();
    }

    fn hear(&mut self) -> Vec<u8> {
        let mut head = [0; 4];
        self.line.read_exact(&mut head).unwrap();
        let mut body = vec![0; u32::from_le_bytes(head) as usize];
        self.line.read_exact(&mut body).unwrap();
        body
    }
}

fn framed(length: usize) -> Vec<u8> {
    [&(length as u32).to_le_bytes()[..], &vec![1; length]].concat()
}

fn middle(mut times: Vec<Duration>) -> String {
    times.sort_unstable();
    let micros = |at: usize| times[at].as_secs_f64() * 1e6;
    format!(
        "{:.1} us, 99% {:.1} us",
        micros(times.len() / 2),
        micros(times.len() * 99 / 100)
    )
}

struct Listening {
    opened: ChannelAddress,
    /// With the moment each was there.
    events: std::sync::mpsc::Receiver<(ChannelEvent, Instant)>,
}

impl Listening {
    fn open() -> Self {
        let _ = edition::choose("stage");
        let opened = background::block_on(open()).unwrap();
        let (into, events) = std::sync::mpsc::channel();
        let id = opened.id;
        listen(id, move |event| {
            if let Some(body) = &event.body {
                consumed(id, body.len() as u32);
            }
            into.send((event, Instant::now())).is_ok()
        });
        Self { opened, events }
    }

    fn join(&self) -> BareCore {
        let core = BareCore::join(&self.opened);
        assert_eq!(self.next().0, None);
        core
    }

    fn next(&self) -> (Option<Vec<u8>>, Instant) {
        let (event, at) = self.events.recv().unwrap();
        (event.body, at)
    }
}

/// `cargo test --release --lib speed -- --ignored --nocapture`, next to the numbers in
/// the description of the old transport.
#[test]
#[ignore = "measures"]
fn speed() {
    let (mut opens, mut joins, mut closes) = (Vec::new(), Vec::new(), Vec::new());
    for _ in 0..500 {
        let begin = Instant::now();
        let channel = Listening::open();
        opens.push(begin.elapsed());
        let core = channel.join();
        joins.push(begin.elapsed());
        let begin = Instant::now();
        background::block_on(close(channel.opened.id));
        closes.push(begin.elapsed());
        drop(core);
    }
    println!("open: {}", middle(opens));
    println!("open until connected: {}", middle(joins));
    println!("close: {}", middle(closes));

    for length in [200, 4 << 10, 50 << 10] {
        let channel = Listening::open();
        let mut core = channel.join();
        const ROUNDS: usize = 5_000;
        let echoing = std::thread::spawn(move || {
            for _ in 0..ROUNDS {
                let body = core.hear();
                core.say(&[&(body.len() as u32).to_le_bytes()[..], &body].concat());
            }
        });
        let times = (0..ROUNDS).map(|_| {
            let body = vec![1; length];
            let begin = Instant::now();
            send(channel.opened.id, body, false);
            let (heard, at) = channel.next();
            assert_eq!(heard.unwrap().len(), length);
            at - begin
        });
        println!("{length} bytes there and back: {}", middle(times.collect()));
        echoing.join().unwrap();
        background::block_on(close(channel.opened.id));
    }

    const LENGTH: usize = 16 << 20;
    const COUNT: usize = 32;
    let rate = |begin: Instant| ((LENGTH * COUNT) >> 20) as f64 / begin.elapsed().as_secs_f64();
    let channel = Listening::open();
    let mut core = channel.join();
    let whole = framed(LENGTH);
    let writing = std::thread::spawn(move || {
        for _ in 0..COUNT {
            core.say(&whole);
        }
        core
    });
    let begin = Instant::now();
    for _ in 0..COUNT {
        assert_eq!(channel.next().0.unwrap().len(), LENGTH);
    }
    println!("receives {:.0} MB/s", rate(begin));
    let mut core = writing.join().unwrap();
    let reading = std::thread::spawn(move || {
        let mut body = vec![0; LENGTH + 4];
        for _ in 0..COUNT {
            core.line.read_exact(&mut body).unwrap();
        }
    });
    let bodies: Vec<_> = (0..COUNT).map(|_| vec![1; LENGTH]).collect();
    let begin = Instant::now();
    for body in bodies {
        while find(channel.opened.id).unwrap().outbox.outcome(1, false) != SendOutcome::Accepted {
            std::thread::sleep(Duration::from_micros(100));
        }
        send(channel.opened.id, body, false);
    }
    reading.join().unwrap();
    println!("sends {:.0} MB/s", rate(begin));
}
