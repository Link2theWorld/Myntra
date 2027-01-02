//! What goes over one line: first the proofs, then messages both ways.

use std::future::Future;
use std::io::{self, IoSlice};
use std::time::Duration;

use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::time::{sleep, timeout};

use super::rules::{
    FIRST_WORD, GREETING, HEAD, Inbox, MOST_IN, MOST_IN_GREETING, Nonce, Outbox, Refusal, Secret,
    Side, is_hang_up, length,
};
use crate::base::{Failure, FailureKind};

const BUFFER: usize = 64 << 10;
/// The system copies what it is given to write, so a large message goes in pieces.
const PIECE: usize = 1 << 20;

pub trait Line: AsyncRead + AsyncWrite + Send + Unpin + 'static {}

impl<T: AsyncRead + AsyncWrite + Send + Unpin + 'static> Line for T {}

/// Both sides show that they know the secret, and neither says it. The core begins.
pub async fn greet(line: &mut impl Line, secret: &Secret, ours: Nonce) -> Result<(), Refusal> {
    let greeting = async {
        let core: Nonce = timeout(FIRST_WORD, hear(line))
            .await
            .map_err(|_| Refusal::Silent)??;
        let proof = secret.prove(Side::Interface, &core, &ours);
        let said = [&ours[..], &proof[..]].concat();
        let length = (said.len() as u32).to_le_bytes();
        line.write_all(&[&length[..], &said[..]].concat())
            .await
            .map_err(|_| Refusal::Left)?;
        let theirs: [u8; 32] = hear(line).await?;
        if secret.is_proven(Side::Core, &core, &ours, &theirs) {
            Ok(())
        } else {
            Err(Refusal::Secret)
        }
    };
    timeout(GREETING, greeting)
        .await
        .unwrap_or(Err(Refusal::Silent))
}

/// Reads no byte more than the message has.
async fn hear<const N: usize>(line: &mut impl Line) -> Result<[u8; N], Refusal> {
    let mut head = [0; HEAD];
    line.read_exact(&mut head)
        .await
        .map_err(|_| Refusal::Left)?;
    if length(head, MOST_IN_GREETING) != Some(N) {
        return Err(Refusal::Length);
    }
    let mut body = [0; N];
    line.read_exact(&mut body)
        .await
        .map_err(|_| Refusal::Left)?;
    Ok(body)
}

/// What a system can do for both directions at the same time. Nothing here waits but
/// the two that say so.
pub trait Wire: Send + Sync + 'static {
    fn readable(&self) -> impl Future<Output = io::Result<()>> + Send;
    fn writable(&self) -> impl Future<Output = io::Result<()>> + Send;
    fn take(&self, into: &mut Vec<u8>) -> io::Result<usize>;
    fn put(&self, pieces: &[IoSlice<'_>]) -> io::Result<usize>;
    /// Called once, before it is dropped.
    fn let_go(&self) {}
}

/// Nothing of a line outlives its last user.
pub struct Held<W: Wire>(pub W);

impl<W: Wire> Drop for Held<W> {
    fn drop(&mut self) {
        self.0.let_go();
    }
}

/// Carries messages until one side is gone. Without a failure the core hung up.
/// `early` is what the core said before it was let in.
pub async fn carry(
    line: &impl Wire,
    early: Vec<u8>,
    inbox: &Inbox,
    outbox: &Outbox,
    say: impl FnMut(Vec<u8>),
) -> Option<Failure> {
    let reading = read(line, early, inbox, say);
    let writing = write(line, outbox);
    tokio::pin!(reading);
    let broken = tokio::select! {
        end = &mut reading => return end,
        broken = writing => broken,
    };
    outbox.close();
    if is_hang_up(&broken) {
        // What the core said before it left is still to be read.
        reading.await
    } else {
        Some(Failure::from_io("channel.broken", &broken))
    }
}

async fn read(
    line: &impl Wire,
    early: Vec<u8>,
    inbox: &Inbox,
    mut say: impl FnMut(Vec<u8>),
) -> Option<Failure> {
    let mut from = Reader::new(line, early);
    loop {
        match from.message(inbox).await {
            Ok(body) => {
                inbox.add(body.len());
                say(body);
            }
            Err(end) => return end,
        }
    }
}

/// Reads ahead, so that many short messages are one call of the system, and reads long
/// ones right to where they stay.
struct Reader<'a, W> {
    line: &'a W,
    ahead: Vec<u8>,
    used: usize,
}

impl<'a, W: Wire> Reader<'a, W> {
    fn new(line: &'a W, early: Vec<u8>) -> Self {
        let mut ahead = Vec::with_capacity(BUFFER);
        ahead.extend_from_slice(&early);
        Self {
            line,
            ahead,
            used: 0,
        }
    }

    async fn message(&mut self, inbox: &Inbox) -> Result<Vec<u8>, Option<Failure>> {
        let mut head = [0; HEAD];
        while self.ahead.len() - self.used < HEAD {
            self.ahead.drain(..self.used);
            self.used = 0;
            more(self.line, &mut self.ahead).await.map_err(ended)?;
        }
        self.copy(&mut head);
        let Some(length) = length(head, MOST_IN) else {
            let said = u32::from_le_bytes(head);
            return Err(Some(
                Failure::new(FailureKind::Invalid, "channel.bad-length")
                    .with_detail(format!("a message of {said} bytes")),
            ));
        };
        inbox.has_room(length).await;
        let mut body = Vec::new();
        body.try_reserve_exact(length).map_err(|error| {
            Some(Failure::new(FailureKind::Other, "channel.no-memory").with_detail(error))
        })?;
        self.body(&mut body, length).await.map_err(|error| {
            log::info!("the core left in the middle of a message");
            ended(error)
        })?;
        Ok(body)
    }

    async fn body(&mut self, body: &mut Vec<u8>, length: usize) -> io::Result<()> {
        loop {
            let here = &self.ahead[self.used..];
            let fits = here.len().min(length - body.len());
            body.extend_from_slice(&here[..fits]);
            self.used += fits;
            if body.len() == length {
                return Ok(());
            }
            self.ahead.clear();
            self.used = 0;
            if length - body.len() < BUFFER {
                more(self.line, &mut self.ahead).await?;
                continue;
            }
            more(self.line, body).await?;
            // The vector may have been given more room than was asked for.
            self.ahead.extend(body.drain(length.min(body.len())..));
        }
    }

    fn copy(&mut self, into: &mut [u8]) {
        let end = self.used + into.len();
        into.copy_from_slice(&self.ahead[self.used..end]);
        self.used = end;
    }
}

/// Waits until there is more, and takes what there is.
async fn more(line: &impl Wire, into: &mut Vec<u8>) -> io::Result<()> {
    loop {
        match line.take(into) {
            Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Ok(_) => return Ok(()),
            Err(error) if error.kind() == io::ErrorKind::WouldBlock => line.readable().await?,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
    }
}

fn ended(error: io::Error) -> Option<Failure> {
    (!is_hang_up(&error)).then(|| Failure::from_io("channel.broken", &error))
}

/// Has no time limit: a computer that sleeps stops one side only, and the rest goes
/// out when it wakes.
async fn write(line: &impl Wire, outbox: &Outbox) -> io::Error {
    loop {
        let mut message = outbox.next().await;
        loop {
            match line.put(&message.pieces(PIECE)) {
                Ok(0) => return io::ErrorKind::WriteZero.into(),
                Ok(written) => {
                    if message.advance(written) {
                        break;
                    }
                }
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    if let Err(error) = line.writable().await {
                        return error;
                    }
                }
                Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
                Err(error) if is_short_of_buffers(&error) => {
                    sleep(Duration::from_millis(5)).await;
                }
                Err(error) => return error,
            }
        }
    }
}

/// The kernel of macOS has none left at the moment, and does not say when it has.
#[cfg(unix)]
fn is_short_of_buffers(error: &io::Error) -> bool {
    error.raw_os_error() == Some(libc::ENOBUFS)
}

#[cfg(windows)]
fn is_short_of_buffers(_error: &io::Error) -> bool {
    false
}

#[cfg(test)]
pub mod tests {
    use super::super::rules::locked;
    use super::*;
    use std::iter::Cycle;
    use std::sync::Mutex;
    use tokio::io::{DuplexStream, duplex};

    const OURS: Nonce = [7; 16];

    /// The core's end, as far as it has to be told apart from a stranger's.
    pub async fn say(line: &mut impl Line, body: &[u8]) -> io::Result<()> {
        line.write_all(&(body.len() as u32).to_le_bytes()).await?;
        line.write_all(body).await
    }

    pub async fn listen(line: &mut impl Line) -> io::Result<Vec<u8>> {
        let mut head = [0; HEAD];
        line.read_exact(&mut head).await?;
        let mut body = vec![0; u32::from_le_bytes(head) as usize];
        line.read_exact(&mut body).await?;
        Ok(body)
    }

    pub async fn introduce(line: &mut impl Line, secret: &str) -> io::Result<()> {
        let core: Nonce = [3; 16];
        say(line, &core).await?;
        let said = listen(line).await?;
        let (interface, proof) = said.split_first_chunk().expect("a nonce and a proof");
        let secret = Secret::known(secret);
        assert!(secret.is_proven(Side::Interface, &core, interface, proof));
        say(line, &secret.prove(Side::Core, &core, interface)).await
    }

    async fn meet(play: impl AsyncFnOnce(DuplexStream)) -> Result<(), Refusal> {
        let (mut here, there) = duplex(256);
        let secret = Secret::known("right");
        let (met, ()) = tokio::join!(greet(&mut here, &secret, OURS), play(there));
        met
    }

    #[tokio::test]
    async fn the_core_is_known_by_the_secret() {
        let met = meet(async |mut there| introduce(&mut there, "right").await.unwrap()).await;
        assert_eq!(met, Ok(()));
    }

    #[tokio::test(start_paused = true)]
    async fn a_stranger_is_told_apart_whatever_it_does() {
        let wrong = meet(async |mut there| {
            say(&mut there, &[3; 16]).await.unwrap();
            let said = listen(&mut there).await.unwrap();
            let interface: Nonce = said[..16].try_into().unwrap();
            let proof = Secret::known("wrong").prove(Side::Core, &[3; 16], &interface);
            say(&mut there, &proof).await.unwrap();
        });
        assert_eq!(wrong.await, Err(Refusal::Secret));

        let echo = meet(async |mut there| {
            say(&mut there, &[3; 16]).await.unwrap();
            let said = listen(&mut there).await.unwrap();
            say(&mut there, &said[16..]).await.unwrap();
        });
        assert_eq!(echo.await, Err(Refusal::Secret));

        for first in [
            &[16, 0, 0, 0, 1][..],
            &[],
            &[16, 0],
            &[48, 0, 0, 0],
            &[0, 0, 0, 0],
            &[255, 255, 255, 255],
            br#"{"id":1}"#,
        ] {
            let met = meet(async |mut there| there.write_all(first).await.unwrap()).await;
            assert!(
                matches!(met, Err(Refusal::Left | Refusal::Length)),
                "{first:?} {met:?}"
            );
        }

        let begin = tokio::time::Instant::now();
        let silent = meet(async |there| {
            sleep(Duration::from_secs(60)).await;
            drop(there);
        });
        assert_eq!(silent.await, Err(Refusal::Silent));
        assert!(begin.elapsed() >= FIRST_WORD);
    }

    /// The first word in time and then nothing takes the longer of the two limits.
    #[tokio::test(start_paused = true)]
    async fn the_whole_greeting_has_a_limit_too() {
        let (mut here, mut there) = duplex(256);
        let begin = tokio::time::Instant::now();
        say(&mut there, &[3; 16]).await.unwrap();
        let met = greet(&mut here, &Secret::known("right"), OURS).await;
        assert_eq!(met, Err(Refusal::Silent));
        assert_eq!(begin.elapsed(), GREETING);
    }

    #[tokio::test]
    async fn a_proof_one_byte_short_is_none() {
        let met = meet(async |mut there| {
            say(&mut there, &[3; 16]).await.unwrap();
            let said = listen(&mut there).await.unwrap();
            let interface: Nonce = said[..16].try_into().unwrap();
            let proof = Secret::known("right").prove(Side::Core, &[3; 16], &interface);
            say(&mut there, &proof[..31]).await.unwrap();
        });
        assert_eq!(met.await, Err(Refusal::Length));
    }

    /// Gives what it was made of in pieces of a few sizes, and then leaves.
    struct Script {
        bytes: Mutex<Vec<u8>>,
        pieces: Mutex<Cycle<std::array::IntoIter<usize, 3>>>,
    }

    impl Wire for Script {
        async fn readable(&self) -> io::Result<()> {
            Ok(())
        }

        async fn writable(&self) -> io::Result<()> {
            Ok(())
        }

        fn take(&self, into: &mut Vec<u8>) -> io::Result<usize> {
            let mut bytes = locked(&self.bytes);
            let piece = locked(&self.pieces).next().unwrap_or(1);
            let taken = bytes.len().min(piece).min(into.capacity() - into.len());
            into.extend(bytes.drain(..taken));
            Ok(taken)
        }

        fn put(&self, _pieces: &[IoSlice<'_>]) -> io::Result<usize> {
            Err(io::ErrorKind::BrokenPipe.into())
        }
    }

    async fn read_all(bytes: &[u8], pieces: [usize; 3]) -> (Vec<Vec<u8>>, Option<Failure>) {
        let script = Script {
            bytes: Mutex::new(bytes.to_vec()),
            pieces: Mutex::new(pieces.into_iter().cycle()),
        };
        let inbox = Inbox::default();
        let mut heard = Vec::new();
        let end = read(&script, Vec::new(), &inbox, |body| {
            inbox.take(body.len());
            heard.push(body);
        })
        .await;
        (heard, end)
    }

    #[tokio::test]
    async fn whole_messages_come_before_the_end_and_half_ones_do_not() {
        let bytes = [&[1, 0, 0, 0, 5][..], &[2, 0, 0, 0, 6, 7], &[9, 0, 0, 0, 1]].concat();
        for (end, whole) in [(5, 1), (8, 1), (11, 2), (13, 2), (16, 2)] {
            for pieces in [[1, 1, 1], [3, 1, 2], [99, 99, 99]] {
                let (heard, failure) = read_all(&bytes[..end], pieces).await;
                assert_eq!(heard, [vec![5], vec![6, 7]][..whole], "up to {end}");
                assert_eq!(failure, None);
            }
        }
    }

    #[tokio::test]
    async fn messages_are_told_apart_however_they_are_cut() {
        let lengths = [1, 65_535, 65_536, 200_000, 3, 70_000, 2, 65_532];
        let message = |at: usize| vec![at as u8; lengths[at]];
        let bytes: Vec<u8> = (0..lengths.len())
            .flat_map(|at| [&(lengths[at] as u32).to_le_bytes()[..], &message(at)].concat())
            .collect();
        for pieces in [[1 << 20; 3], [8192; 3], [5, 65_536, 4099]] {
            let (heard, failure) = read_all(&bytes, pieces).await;
            assert_eq!(failure, None);
            assert_eq!(heard.len(), lengths.len());
            assert!((0..lengths.len()).all(|at| heard[at] == message(at)));
        }
    }

    #[tokio::test]
    async fn a_length_nobody_may_send_ends_the_line() {
        for length in [0, MOST_IN as u32 + 1, u32::MAX] {
            let bytes = [&[1, 0, 0, 0, 5][..], &length.to_le_bytes()].concat();
            let (heard, failure) = read_all(&bytes, [4, 1, 9]).await;
            assert_eq!(heard, [[5]]);
            assert_eq!(failure.unwrap().code, "channel.bad-length");
        }
    }

    /// The same seeds every time, so that a failure can be looked into.
    #[tokio::test(start_paused = true)]
    async fn noise_neither_crashes_nor_fools_anybody() {
        let mut state = 0x2027_0101_u64;
        let mut noise = move || {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state
        };
        for round in 0..2_000 {
            let mut bytes: Vec<u8> = (0..noise() % 200).map(|_| noise() as u8).collect();
            if round % 2 == 0 && bytes.len() > 4 {
                bytes[..4].copy_from_slice(&[16, 0, 0, 0]);
            }
            let met = meet(async |mut there| {
                let _ = there.write_all(&bytes).await;
            });
            assert!(met.await.is_err());

            for at in (0..bytes.len().saturating_sub(4)).step_by(9) {
                bytes[at..at + 4].copy_from_slice(&(noise() as u32 % 12).to_le_bytes());
            }
            let (heard, _) = read_all(&bytes, [round % 7 + 1, 50, 3]).await;
            assert!(heard.iter().map(Vec::len).sum::<usize>() <= bytes.len());
        }
    }

    /// The core answered and left at once, while there was still something to send it.
    #[tokio::test]
    async fn the_last_answer_arrives_although_nothing_can_be_sent_any_more() {
        let line = Script {
            bytes: Mutex::new([&[6, 0, 0, 0][..], b"answer"].concat()),
            pieces: Mutex::new([1, 2, 1].into_iter().cycle()),
        };
        let (inbox, outbox) = (Inbox::default(), Outbox::default());
        outbox.open(Box::new(|_| Err(io::ErrorKind::BrokenPipe.into())));
        outbox.send(vec![1; 100], false);
        let mut heard = Vec::new();
        let end = carry(&line, Vec::new(), &inbox, &outbox, |body| heard.push(body)).await;
        assert_eq!(end, None);
        assert_eq!(heard, [b"answer"]);
    }

    #[tokio::test]
    async fn what_was_said_early_is_the_start_of_the_first_message() {
        let script = Script {
            bytes: Mutex::new(vec![0, 0, 0, 8, 9]),
            pieces: Mutex::new([1, 2, 1].into_iter().cycle()),
        };
        let mut heard = Vec::new();
        let end = read(&script, vec![2], &Inbox::default(), |body| heard.push(body)).await;
        assert_eq!(end, None);
        assert_eq!(heard, [[8, 9]]);
    }
}
