//! What both ends of the line have agreed on, and the decisions that need no system.

use std::collections::VecDeque;
use std::fmt::{self, Display, Write};
use std::io::{self, IoSlice};
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use hmac::{Hmac, KeyInit, Mac};
use sha2::Sha256;
use tokio::sync::Notify;
use tokio::time::Instant;
use zeroize::Zeroizing;

use crate::api::channel::SendOutcome;
use crate::base::{Failure, FailureKind};

pub const HEAD: usize = 4;
pub const MOST_IN: usize = 64 << 20;
pub const MOST_OUT: usize = 64 << 20;
pub const MOST_IN_GREETING: usize = 64;
/// What the interface may be behind with before the core is made to wait.
pub const MOST_UNREAD: usize = 32 << 20;
/// What the core may be behind with, without the message that is being written.
pub const MOST_UNSENT: usize = 16 << 20;
/// Credit and cancellations go on top of that.
pub const MOST_URGENT: usize = 64 << 10;
/// What the interface's own thread copies into the system before it goes on.
const MOST_AT_ONCE: usize = 64 << 10;

pub const OPENING: Duration = Duration::from_secs(10);
/// From the moment starting the core has come back.
pub const CONNECTING: Duration = Duration::from_secs(10);
pub const FIRST_WORD: Duration = Duration::from_secs(3);
pub const GREETING: Duration = Duration::from_secs(10);
/// The Helper takes up to this long to start the core and say which process it is.
pub const PROCESS_ID: Duration = Duration::from_secs(15);

const PROTOCOL: &[u8] = b"concord-ipc/1";
const LONGEST_PAUSE: Duration = Duration::from_secs(1);

pub type Nonce = [u8; 16];
pub type Proof = [u8; 32];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    Core = 1,
    Interface = 2,
}

/// Thirty-two hexadecimal digits out of the system's generator.
pub fn random_name() -> Result<String, Failure> {
    let digits = random::<16>()?;
    let mut name = String::with_capacity(32);
    for byte in digits {
        let _ = write!(name, "{byte:02x}");
    }
    Ok(name)
}

pub fn random<const N: usize>() -> Result<[u8; N], Failure> {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).map_err(|error| {
        Failure::new(FailureKind::Other, "channel.no-random").with_detail(error)
    })?;
    Ok(bytes)
}

/// Has no `Debug`, so that nothing can print it by accident.
pub struct Secret(Zeroizing<String>);

impl Secret {
    pub fn new() -> Result<Self, Failure> {
        Ok(Self(Zeroizing::new(random_name()?)))
    }

    #[cfg(test)]
    pub fn known(text: &str) -> Self {
        Self(Zeroizing::new(text.to_owned()))
    }

    pub fn reveal(&self) -> &str {
        &self.0
    }

    pub fn prove(&self, side: Side, core: &Nonce, interface: &Nonce) -> Proof {
        self.mac(side, core, interface)
            .finalize()
            .into_bytes()
            .into()
    }

    /// Takes as long whatever is wrong.
    pub fn is_proven(&self, by: Side, core: &Nonce, interface: &Nonce, proof: &[u8]) -> bool {
        self.mac(by, core, interface).verify_slice(proof).is_ok()
    }

    fn mac(&self, side: Side, core: &Nonce, interface: &Nonce) -> Hmac<Sha256> {
        let mut mac =
            Hmac::<Sha256>::new_from_slice(self.0.as_bytes()).expect("a key of any length will do");
        mac.update(PROTOCOL);
        mac.update(&[side as u8]);
        mac.update(core);
        mac.update(interface);
        mac
    }
}

/// How long the message behind this head is, unless nobody may send one like it.
pub fn length(head: [u8; HEAD], most: usize) -> Option<usize> {
    let length = usize::try_from(u32::from_le_bytes(head)).ok()?;
    (1..=most).contains(&length).then_some(length)
}

/// The other side is no longer there, which is no fault of the line.
pub fn is_hang_up(error: &io::Error) -> bool {
    const PIPE_NOT_CONNECTED: i32 = 233;
    matches!(
        error.kind(),
        io::ErrorKind::BrokenPipe
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::NotConnected
            | io::ErrorKind::UnexpectedEof
    ) || (cfg!(windows) && error.raw_os_error() == Some(PIPE_NOT_CONNECTED))
}

/// Why somebody was sent away. The core is still waited for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Account,
    Silent,
    Left,
    Length,
    Secret,
    LeftAfterwards,
}

impl Display for Refusal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::Account => "it runs as another account",
            Self::Silent => "it took too long to say who it is",
            Self::Left => "it left before it said who it is",
            Self::Length => "it did not say who it is",
            Self::Secret => "it does not know the secret",
            Self::LeftAfterwards => "it knew the secret, and left before its process was known",
        })
    }
}

/// The pause before the system is asked again after it refused.
#[derive(Default)]
pub struct Backoff {
    pause: Duration,
    until: Option<Instant>,
}

impl Backoff {
    pub async fn wait(&self) {
        if let Some(until) = self.until {
            tokio::time::sleep_until(until).await;
        }
    }

    pub fn failed(&mut self) {
        self.pause = (self.pause * 2).clamp(Duration::from_millis(5), LONGEST_PAUSE);
        self.until = Some(Instant::now() + self.pause);
    }

    pub fn worked(&mut self) {
        *self = Self::default();
    }
}

/// How far the interface is behind with what the core said.
#[derive(Default)]
pub struct Inbox {
    unread: Mutex<usize>,
    read: Notify,
}

impl Inbox {
    /// One message of any size may come while there is nothing else.
    pub async fn has_room(&self, length: usize) {
        loop {
            let read = self.read.notified();
            {
                let unread = locked(&self.unread);
                if *unread == 0 || *unread + length <= MOST_UNREAD {
                    return;
                }
            }
            read.await;
        }
    }

    pub fn add(&self, length: usize) {
        *locked(&self.unread) += length;
    }

    pub fn take(&self, length: usize) {
        {
            let mut unread = locked(&self.unread);
            *unread = unread.saturating_sub(length);
        }
        self.read.notify_one();
    }
}

/// Writes what the system takes right now, and never waits.
pub type Put = Box<dyn Fn(&[IoSlice<'_>]) -> io::Result<usize> + Send>;

/// What still has to be written, in the order it was given.
#[derive(Default)]
pub struct Outbox {
    unsent: Mutex<Unsent>,
    posted: Notify,
}

#[derive(Default)]
struct Unsent {
    /// Missing while there is no core to write to.
    put: Option<Put>,
    /// The writer has a message that is not in the queue any more.
    is_writing: bool,
    messages: VecDeque<Outgoing>,
    plain: usize,
    urgent: usize,
}

impl Outbox {
    pub fn open(&self, put: Put) {
        locked(&self.unsent).put = Some(put);
    }

    pub fn close(&self) {
        *locked(&self.unsent) = Unsent::default();
    }

    /// What would come of a message of that length.
    pub fn outcome(&self, length: usize, is_urgent: bool) -> SendOutcome {
        locked(&self.unsent).outcome(length, is_urgent)
    }

    /// Writes at once what the system takes at once, which saves waking a thread, and
    /// leaves the rest to the writer.
    pub fn send(&self, body: Vec<u8>, is_urgent: bool) -> SendOutcome {
        let length = body.len();
        {
            let mut unsent = locked(&self.unsent);
            let outcome = unsent.outcome(length, is_urgent);
            if outcome != SendOutcome::Accepted {
                return outcome;
            }
            let mut message = Outgoing::new(body, is_urgent);
            if let (false, true, Some(put)) =
                (unsent.is_writing, unsent.messages.is_empty(), &unsent.put)
            {
                // What goes wrong here goes wrong again for the writer, and it tells.
                let written = put(&message.pieces(MOST_AT_ONCE)).unwrap_or(0);
                if message.advance(written) {
                    return SendOutcome::Accepted;
                }
            }
            *unsent.count(is_urgent) += length;
            unsent.messages.push_back(message);
        }
        self.posted.notify_one();
        SendOutcome::Accepted
    }

    /// Waits for the next message to write. The one before it is done with by then.
    pub async fn next(&self) -> Outgoing {
        loop {
            let posted = self.posted.notified();
            {
                let mut unsent = locked(&self.unsent);
                let next = unsent.messages.pop_front();
                unsent.is_writing = next.is_some();
                if let Some(next) = next {
                    *unsent.count(next.is_urgent) -= next.body.len();
                    return next;
                }
            }
            posted.await;
        }
    }
}

impl Unsent {
    fn outcome(&self, length: usize, is_urgent: bool) -> SendOutcome {
        if self.put.is_none() {
            SendOutcome::Closed
        } else if length == 0 || length > MOST_OUT {
            SendOutcome::TooLarge
        } else if self.plain < MOST_UNSENT || (is_urgent && self.urgent + length <= MOST_URGENT) {
            SendOutcome::Accepted
        } else {
            SendOutcome::Busy
        }
    }

    fn count(&mut self, is_urgent: bool) -> &mut usize {
        if is_urgent {
            &mut self.urgent
        } else {
            &mut self.plain
        }
    }
}

pub struct Outgoing {
    head: [u8; HEAD],
    body: Vec<u8>,
    is_urgent: bool,
    /// Of both.
    written: usize,
}

impl Outgoing {
    fn new(body: Vec<u8>, is_urgent: bool) -> Self {
        Self {
            head: (body.len() as u32).to_le_bytes(),
            body,
            is_urgent,
            written: 0,
        }
    }

    /// What comes next, and no more than `most` of it.
    pub fn pieces(&self, most: usize) -> [IoSlice<'_>; 2] {
        let head = &self.head[self.written.min(HEAD)..];
        let body = &self.body[self.written.saturating_sub(HEAD)..];
        [head, &body[..body.len().min(most)]].map(IoSlice::new)
    }

    /// True once all of it is written.
    pub fn advance(&mut self, written: usize) -> bool {
        self.written += written;
        self.written >= HEAD + self.body.len()
    }
}

pub fn locked<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    /// A system that takes `room` bytes and then nothing more.
    fn outbox(room: usize) -> (Outbox, Arc<Mutex<Vec<u8>>>) {
        let outbox = Outbox::default();
        let written = Arc::new(Mutex::new(Vec::new()));
        let into = written.clone();
        outbox.open(Box::new(move |pieces| {
            let mut into = locked(&into);
            let before = into.len();
            for piece in pieces {
                let fits = piece.len().min(room - into.len());
                into.extend_from_slice(&piece[..fits]);
            }
            match into.len() - before {
                0 => Err(io::ErrorKind::WouldBlock.into()),
                taken => Ok(taken),
            }
        }));
        (outbox, written)
    }

    fn stuck() -> Outbox {
        outbox(0).0
    }

    /// In pieces of some odd size, as the writer would.
    fn write_out(mut message: Outgoing, into: &mut Vec<u8>) {
        loop {
            let before = into.len();
            for piece in message.pieces(777) {
                into.extend_from_slice(&piece);
            }
            if message.advance(into.len() - before) {
                return;
            }
        }
    }

    /// Worked out apart from this code, from the description of the format.
    #[test]
    fn the_proofs_are_the_agreed_ones() {
        let secret = Secret::known("0123456789abcdef0123456789abcdef");
        let core: Nonce = std::array::from_fn(|at| at as u8 + 1);
        let interface: Nonce = std::array::from_fn(|at| at as u8 + 17);
        let hex = |side| {
            secret
                .prove(side, &core, &interface)
                .iter()
                .fold(String::new(), |text, byte| format!("{text}{byte:02x}"))
        };
        assert_eq!(
            hex(Side::Interface),
            "0e9ebf29efd273e966ce128e3f6adb19a7e52b419e7c32a3d21c940e145fa56f"
        );
        assert_eq!(
            hex(Side::Core),
            "4c1b89365b44dc2258ad724caeb98ec37695a565e62e82b5ccc57574d95be7a7"
        );
    }

    #[test]
    fn a_proof_counts_for_one_side_one_secret_and_one_pair_of_nonces() {
        let secret = Secret::known("one");
        let (a, b) = ([1; 16], [2; 16]);
        let proof = secret.prove(Side::Core, &a, &b);
        assert!(secret.is_proven(Side::Core, &a, &b, &proof));
        assert!(!secret.is_proven(Side::Interface, &a, &b, &proof));
        assert!(!secret.is_proven(Side::Core, &b, &a, &proof));
        assert!(!Secret::known("two").is_proven(Side::Core, &a, &b, &proof));
        assert!(!secret.is_proven(Side::Core, &a, &b, &proof[..31]));
        assert!(!secret.is_proven(Side::Core, &a, &b, &[]));
        assert!(!secret.is_proven(Side::Core, &a, &b, &[&proof[..], &[0]].concat()));
    }

    #[test]
    fn secrets_and_names_are_random_hexadecimal() {
        let names = [random_name().unwrap(), random_name().unwrap()];
        assert_ne!(names[0], names[1]);
        for name in names {
            assert_eq!(name.len(), 32);
            assert!(
                name.bytes()
                    .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
            );
        }
    }

    #[test]
    fn a_length_is_from_one_to_the_most() {
        let read = |length: u32, most| super::length(length.to_le_bytes(), most);
        assert_eq!(read(0, MOST_IN), None);
        assert_eq!(read(1, MOST_IN), Some(1));
        assert_eq!(read(MOST_IN as u32, MOST_IN), Some(MOST_IN));
        assert_eq!(read(MOST_IN as u32 + 1, MOST_IN), None);
        assert_eq!(read(u32::MAX, MOST_IN), None);
        assert_eq!(read(65, MOST_IN_GREETING), None);
    }

    #[test]
    fn nothing_is_taken_before_the_core_is_there_or_after_it_left() {
        let outbox = Outbox::default();
        assert_eq!(outbox.send(vec![1], false), SendOutcome::Closed);
        outbox.open(Box::new(|_| Err(io::ErrorKind::WouldBlock.into())));
        assert_eq!(outbox.send(vec![1], false), SendOutcome::Accepted);
        outbox.close();
        assert_eq!(outbox.send(vec![1], true), SendOutcome::Closed);
        assert!(locked(&outbox.unsent).messages.is_empty());
    }

    #[test]
    fn a_message_has_to_fit_the_format() {
        let outbox = stuck();
        assert_eq!(outbox.outcome(0, false), SendOutcome::TooLarge);
        assert_eq!(outbox.outcome(MOST_OUT, false), SendOutcome::Accepted);
        assert_eq!(outbox.outcome(MOST_OUT + 1, false), SendOutcome::TooLarge);
    }

    /// Testing the speed of a whole group sends dozens of them at once.
    #[test]
    fn short_messages_are_limited_by_size_and_not_by_number() {
        let outbox = stuck();
        for _ in 0..10_000 {
            assert_eq!(outbox.send(vec![1; 200], false), SendOutcome::Accepted);
        }
    }

    #[test]
    fn a_full_queue_says_busy_and_still_takes_what_is_urgent() {
        let outbox = stuck();
        assert_eq!(
            outbox.send(vec![1; MOST_UNSENT - 1], false),
            SendOutcome::Accepted
        );
        assert_eq!(
            outbox.send(vec![1; MOST_OUT], false),
            SendOutcome::Accepted,
            "one more goes in whatever its size"
        );
        assert_eq!(outbox.send(vec![1], false), SendOutcome::Busy);
        for _ in 0..64 {
            assert_eq!(outbox.send(vec![1; 1024], true), SendOutcome::Accepted);
        }
        assert_eq!(outbox.send(vec![1], true), SendOutcome::Busy);
    }

    #[tokio::test]
    async fn the_message_being_written_is_not_waiting_any_more() {
        let outbox = stuck();
        assert_eq!(outbox.send(vec![1; 20 << 20], false), SendOutcome::Accepted);
        assert_eq!(outbox.send(vec![1], false), SendOutcome::Busy);
        let _being_written = outbox.next().await;
        assert_eq!(outbox.send(vec![1], false), SendOutcome::Accepted);
    }

    #[tokio::test]
    async fn what_was_given_is_written_in_that_order() {
        let lengths = [1, 7, 500, 1019, 3, 90_000, 1, 900, 200, 2];
        for room in [0, 2, 4, 5, 300, 2000, 70_000, 200_000] {
            let (outbox, written) = outbox(room);
            let mut expected = Vec::new();
            for (at, length) in lengths.into_iter().enumerate() {
                let body = vec![at as u8; length];
                expected.extend_from_slice(&(length as u32).to_le_bytes());
                expected.extend_from_slice(&body);
                assert_eq!(outbox.send(body, at % 3 == 0), SendOutcome::Accepted);
            }
            let mut all = locked(&written).clone();
            while !locked(&outbox.unsent).messages.is_empty() {
                write_out(outbox.next().await, &mut all);
            }
            assert!(all == expected, "with room for {room}");
            let unsent = locked(&outbox.unsent);
            assert_eq!((unsent.plain, unsent.urgent), (0, 0));
        }
    }

    /// Or a later message would be in the middle of an earlier one.
    #[tokio::test]
    async fn nothing_is_written_past_the_writer() {
        let (outbox, written) = outbox(6);
        outbox.send(vec![1; 9], false);
        assert_eq!(locked(&written).len(), 6);
        let _being_written = outbox.next().await;
        locked(&written).clear();
        outbox.send(vec![2], false);
        assert!(locked(&written).is_empty());
    }

    #[tokio::test]
    async fn the_writer_wakes_for_a_message_that_comes_later() {
        let outbox = Arc::new(stuck());
        let writer = tokio::spawn({
            let outbox = outbox.clone();
            async move { outbox.next().await.body }
        });
        tokio::task::yield_now().await;
        outbox.send(vec![9], false);
        assert_eq!(writer.await.unwrap(), [9]);
    }

    #[tokio::test]
    async fn the_core_waits_once_the_interface_is_behind() {
        let inbox = Inbox::default();
        inbox.has_room(MOST_IN).await;
        inbox.add(MOST_UNREAD - 10);
        inbox.has_room(10).await;
        let waiting = inbox.has_room(11);
        tokio::pin!(waiting);
        let stuck = tokio::time::timeout(Duration::from_millis(20), &mut waiting).await;
        assert!(stuck.is_err());
        inbox.take(1);
        waiting.await;
        inbox.take(usize::MAX);
        inbox.has_room(MOST_IN).await;
    }

    #[tokio::test(start_paused = true)]
    async fn the_pause_grows_to_a_second_and_starts_over() {
        let mut backoff = Backoff::default();
        let begin = Instant::now();
        backoff.wait().await;
        assert_eq!(begin.elapsed(), Duration::ZERO);
        for _ in 0..12 {
            backoff.failed();
        }
        let begin = Instant::now();
        backoff.wait().await;
        assert_eq!(begin.elapsed(), LONGEST_PAUSE);
        backoff.worked();
        backoff.failed();
        assert_eq!(backoff.pause, Duration::from_millis(5));
    }

    #[test]
    fn leaving_is_told_apart_from_breaking() {
        for kind in [
            io::ErrorKind::BrokenPipe,
            io::ErrorKind::ConnectionReset,
            io::ErrorKind::UnexpectedEof,
        ] {
            assert!(is_hang_up(&kind.into()), "{kind}");
        }
        assert!(!is_hang_up(&io::ErrorKind::PermissionDenied.into()));
    }
}
