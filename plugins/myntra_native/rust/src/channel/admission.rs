//! Who is let in: a process of the right account that knows the secret and is the one
//! that was started. Everybody else is sent away, and the core is waited for on.

use std::future::{Future, poll_fn};
use std::io;
use std::pin::Pin;
use std::task::Poll;

use tokio::io::AsyncReadExt;
use tokio::sync::watch;
use tokio::time::{Instant, sleep_until, timeout_at};

use super::line::{Line, greet};
use super::rules::{Backoff, CONNECTING, PROCESS_ID, Refusal, Secret, random};
use crate::base::{Failure, FailureKind};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Caller {
    pub is_allowed: bool,
    /// Missing where the system does not say.
    pub pid: Option<u32>,
}

/// Where a system lets callers in.
pub trait Door: Send {
    type Line: Line;
    /// How many it can deal with side by side. The rest wait outside, and are not sent
    /// away, because one of them may be the core.
    const AT_ONCE: usize;

    /// Safe to drop and ask again.
    fn next(&mut self) -> impl Future<Output = io::Result<(Self::Line, Caller)>> + Send;

    fn turn_away(&mut self, line: Self::Line);
}

/// What came of starting the core.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Started {
    pub pid: Option<u32>,
}

pub type News = watch::Receiver<Option<Started>>;

pub struct Admitted<L> {
    pub line: L,
    pub pid: Option<u32>,
    pub early: Vec<u8>,
}

enum Visit<L> {
    Proven(L, Option<u32>, Instant),
    Refused(L, Refusal),
    /// It knew the secret, and left while its process was still to be compared.
    Left(L, Option<u32>),
    Ready(Admitted<L>),
    /// Nobody said which process the core is.
    Unnamed,
}

type Pending<'a, L> = Pin<Box<dyn Future<Output = Visit<L>> + Send + 'a>>;

pub async fn admit<D: Door>(
    door: &mut D,
    secret: &Secret,
    mut news: News,
) -> Result<Admitted<D::Line>, Failure> {
    let mut visits: Vec<Pending<'_, D::Line>> = Vec::with_capacity(D::AT_ONCE);
    let mut proven = Proven::default();
    let mut complaints = Vec::new();
    let mut backoff = Backoff::default();
    let mut deadline = None;
    loop {
        let visit = tokio::select! {
            biased;
            _ = sleep_until(deadline.unwrap_or_else(Instant::now)), if deadline.is_some() => {
                return Err(Failure::new(FailureKind::TimedOut, "channel.core-timed-out"));
            }
            Ok(_) = news.changed(), if deadline.is_none() => {
                deadline = Some(Instant::now() + CONNECTING);
                proven.judge(&news)?;
                continue;
            }
            visit = any(&mut visits) => visit,
            (line, caller) = arrival(door, &mut backoff), if visits.len() < D::AT_ONCE => {
                if caller.is_allowed {
                    visits.push(Box::pin(meet(line, caller.pid, secret)));
                } else {
                    complain(&mut complaints, Refusal::Account);
                    door.turn_away(line);
                }
                continue;
            }
        };
        match visit {
            Visit::Refused(line, refusal) => {
                complain(&mut complaints, refusal);
                door.turn_away(line);
            }
            Visit::Left(line, pid) => {
                complain(&mut complaints, Refusal::LeftAfterwards);
                proven.left.extend(pid);
                proven.judge(&news)?;
                door.turn_away(line);
            }
            Visit::Proven(line, pid, since) => {
                proven.pids.extend(pid);
                visits.push(Box::pin(linger(line, pid, since, news.clone())));
            }
            Visit::Ready(admitted) => {
                proven.judge(&news)?;
                if admitted.pid.is_none() {
                    log::warn!("the system does not say which process the core is");
                }
                return Ok(admitted);
            }
            Visit::Unnamed => {
                return Err(Failure::new(FailureKind::TimedOut, "channel.no-process-id"));
            }
        }
    }
}

/// The processes that knew the secret, which only the core was told.
#[derive(Default)]
struct Proven {
    pids: Vec<u32>,
    left: Vec<u32>,
}

impl Proven {
    fn judge(&self, news: &News) -> Result<(), Failure> {
        let Some(Started { pid: Some(core) }) = *news.borrow() else {
            return Ok(());
        };
        if let Some(other) = self.pids.iter().find(|pid| **pid != core) {
            return Err(
                Failure::new(FailureKind::Denied, "channel.wrong-process").with_detail(format!(
                    "process {other} knew the secret, and the core is {core}"
                )),
            );
        }
        if self.left.contains(&core) {
            return Err(Failure::closed("channel.core-left"));
        }
        Ok(())
    }
}

/// Once for each reason: a stranger that tries again and again would fill the log.
fn complain(complaints: &mut Vec<Refusal>, refusal: Refusal) {
    if !complaints.contains(&refusal) {
        complaints.push(refusal);
        log::warn!("sent somebody away from the core's line: {refusal}");
    }
}

async fn any<L>(visits: &mut Vec<Pending<'_, L>>) -> Visit<L> {
    poll_fn(|context| {
        for at in 0..visits.len() {
            if let Poll::Ready(visit) = visits[at].as_mut().poll(context) {
                drop(visits.swap_remove(at));
                return Poll::Ready(visit);
            }
        }
        Poll::Pending
    })
    .await
}

/// Somebody who is gone again by now, or too many files open, passes.
async fn arrival<D: Door>(door: &mut D, backoff: &mut Backoff) -> (D::Line, Caller) {
    loop {
        backoff.wait().await;
        match door.next().await {
            Ok(arrival) => {
                backoff.worked();
                return arrival;
            }
            Err(error) => {
                log::warn!("could not let anybody in: {error}");
                backoff.failed();
            }
        }
    }
}

async fn meet<L: Line>(mut line: L, pid: Option<u32>, secret: &Secret) -> Visit<L> {
    let since = Instant::now();
    let met = match random() {
        Ok(ours) => greet(&mut line, secret, ours).await,
        Err(_) => Err(Refusal::Left),
    };
    match met {
        Ok(()) => Visit::Proven(line, pid, since),
        Err(refusal) => Visit::Refused(line, refusal),
    }
}

/// The core may be faster than the answer that says which process it is.
async fn linger<L: Line>(
    mut line: L,
    pid: Option<u32>,
    since: Instant,
    mut news: News,
) -> Visit<L> {
    let mut early = Vec::with_capacity(1);
    let named = timeout_at(since + PROCESS_ID, async {
        let mut first = [0; 1];
        tokio::select! {
            biased;
            _ = news.wait_for(Option::is_some) => return true,
            read = line.read(&mut first) => match read {
                Ok(1) => early.push(first[0]),
                _ => return false,
            },
        }
        news.wait_for(Option::is_some).await.is_ok()
    })
    .await;
    match named {
        Ok(true) => Visit::Ready(Admitted { line, pid, early }),
        Ok(false) => Visit::Left(line, pid),
        Err(_) => Visit::Unnamed,
    }
}

#[cfg(test)]
mod tests {
    use super::super::line::tests::{introduce, listen, say};
    use super::super::rules::{FIRST_WORD, GREETING};
    use super::*;
    use std::time::Duration;
    use tokio::io::{AsyncWriteExt, DuplexStream, duplex};
    use tokio::sync::mpsc;
    use tokio::task::JoinHandle;
    use tokio::time::sleep;

    const CORE: u32 = 42;

    struct Hall {
        callers: mpsc::UnboundedReceiver<io::Result<(DuplexStream, Caller)>>,
    }

    impl Door for Hall {
        type Line = DuplexStream;
        const AT_ONCE: usize = 8;

        async fn next(&mut self) -> io::Result<(DuplexStream, Caller)> {
            self.callers.recv().await.expect("the street is open")
        }

        fn turn_away(&mut self, _line: DuplexStream) {}
    }

    struct Scene {
        street: mpsc::UnboundedSender<io::Result<(DuplexStream, Caller)>>,
        news: watch::Sender<Option<Started>>,
        admission: JoinHandle<Result<Admitted<DuplexStream>, Failure>>,
    }

    fn scene() -> Scene {
        let (street, callers) = mpsc::unbounded_channel();
        let (news, heard) = watch::channel(None);
        let admission = tokio::spawn(async move {
            let secret = Secret::known("right");
            admit(&mut Hall { callers }, &secret, heard).await
        });
        Scene {
            street,
            news,
            admission,
        }
    }

    impl Scene {
        fn call(&self, pid: impl Into<Option<u32>>) -> DuplexStream {
            self.call_as(true, pid.into())
        }

        fn call_as(&self, is_allowed: bool, pid: Option<u32>) -> DuplexStream {
            let (here, there) = duplex(1024);
            let caller = Caller { is_allowed, pid };
            self.street.send(Ok((here, caller))).unwrap();
            there
        }

        fn started(&self, pid: impl Into<Option<u32>>) {
            self.news.send_replace(Some(Started { pid: pid.into() }));
        }

        async fn outcome(self) -> Result<Option<u32>, String> {
            match self.admission.await.unwrap() {
                Ok(admitted) => Ok(admitted.pid),
                Err(failure) => Err(failure.code),
            }
        }
    }

    #[tokio::test(start_paused = true)]
    async fn the_core_gets_in_before_or_after_its_start_has_come_back() {
        for seconds in [0, 5, 14] {
            let scene = scene();
            let mut core = scene.call(CORE);
            introduce(&mut core, "right").await.unwrap();
            sleep(Duration::from_secs(seconds)).await;
            scene.started(CORE);
            assert_eq!(scene.outcome().await, Ok(Some(CORE)));
        }
        let scene = scene();
        scene.started(CORE);
        sleep(Duration::from_secs(9)).await;
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        assert_eq!(scene.outcome().await, Ok(Some(CORE)));
    }

    #[tokio::test(start_paused = true)]
    async fn strangers_cost_the_core_nothing() {
        let scene = scene();
        scene.started(CORE);
        let silent = scene.call(7);
        let mut rude = scene.call(8);
        rude.write_all(b"GET / HTTP/1.1\r\n\r\n").await.unwrap();
        let mut wrong = scene.call(9);
        say(&mut wrong, &[1; 16]).await.unwrap();
        listen(&mut wrong).await.unwrap();
        say(&mut wrong, &[0; 32]).await.unwrap();
        drop(scene.call(10));
        let other = scene.call_as(false, Some(CORE));
        scene
            .street
            .send(Err(io::Error::other("no files")))
            .unwrap();

        let begin = Instant::now();
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        assert_eq!(scene.outcome().await, Ok(Some(CORE)));
        assert!(begin.elapsed() < Duration::from_millis(50));
        drop((silent, rude, wrong, other));
    }

    /// Of ten that say nothing eight are looked at, and go after three seconds.
    #[tokio::test(start_paused = true)]
    async fn a_full_hall_empties_and_the_core_behind_it_gets_in() {
        let scene = scene();
        scene.started(CORE);
        let begin = Instant::now();
        let crowd: Vec<_> = (0..10).map(|pid| scene.call(pid)).collect();
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        assert_eq!(scene.outcome().await, Ok(Some(CORE)));
        let waited = begin.elapsed();
        assert!((FIRST_WORD..FIRST_WORD * 4 / 3).contains(&waited));
        drop(crowd);
    }

    #[tokio::test(start_paused = true)]
    async fn another_process_with_the_secret_fails_the_start() {
        let after = scene();
        after.started(CORE);
        let mut thief = after.call(7);
        introduce(&mut thief, "right").await.unwrap();
        assert_eq!(after.outcome().await, Err("channel.wrong-process".into()));

        let before = scene();
        let mut core = before.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        let mut thief = before.call(7);
        introduce(&mut thief, "right").await.unwrap();
        sleep(Duration::from_secs(1)).await;
        before.started(CORE);
        assert_eq!(before.outcome().await, Err("channel.wrong-process".into()));
    }

    #[tokio::test(start_paused = true)]
    async fn without_a_process_to_compare_the_secret_decides() {
        for (said, seen) in [(None, Some(7)), (Some(CORE), None), (None, None)] {
            let scene = scene();
            let mut core = scene.call(seen);
            introduce(&mut core, "right").await.unwrap();
            scene.started(said);
            assert_eq!(scene.outcome().await, Ok(seen));
        }
    }

    #[tokio::test(start_paused = true)]
    async fn a_core_whose_process_nobody_names_is_given_up() {
        let scene = scene();
        let begin = Instant::now();
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        assert_eq!(scene.outcome().await, Err("channel.no-process-id".into()));
        assert_eq!(begin.elapsed(), PROCESS_ID);
        drop(core);
    }

    /// The ten seconds are the core's own, however long starting it took.
    #[tokio::test(start_paused = true)]
    async fn the_core_has_ten_seconds_from_its_start() {
        let scene = scene();
        sleep(Duration::from_secs(100)).await;
        scene.started(CORE);
        let begin = Instant::now();
        assert_eq!(scene.outcome().await, Err("channel.core-timed-out".into()));
        assert_eq!(begin.elapsed(), CONNECTING);
    }

    #[tokio::test(start_paused = true)]
    async fn a_core_that_left_during_the_start_does_not_count() {
        let scene = scene();
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        sleep(Duration::from_millis(1)).await;
        drop(core);
        sleep(Duration::from_secs(1)).await;
        scene.started(CORE);
        let begin = Instant::now();
        assert_eq!(scene.outcome().await, Err("channel.core-left".into()));
        assert!(begin.elapsed() < Duration::from_secs(1));
    }

    #[tokio::test(start_paused = true)]
    async fn what_the_core_says_early_is_kept() {
        let scene = scene();
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        say(&mut core, b"early").await.unwrap();
        sleep(Duration::from_secs(1)).await;
        scene.started(CORE);
        let mut admitted = scene.admission.await.unwrap().ok().unwrap();
        let mut rest = [0; 8];
        admitted.line.read_exact(&mut rest).await.unwrap();
        assert_eq!([&admitted.early[..], &rest].concat(), b"\x05\0\0\0early");
    }

    /// A caller that speaks in time and then stops keeps its place no longer than that.
    #[tokio::test(start_paused = true)]
    async fn nobody_keeps_a_place_for_long() {
        let scene = scene();
        let mut slow: Vec<_> = (0..8).map(|pid| scene.call(pid)).collect();
        for line in &mut slow {
            say(line, &[1; 16]).await.unwrap();
        }
        sleep(GREETING - Duration::from_secs(1)).await;
        scene.started(CORE);
        let mut core = scene.call(CORE);
        introduce(&mut core, "right").await.unwrap();
        assert_eq!(scene.outcome().await, Ok(Some(CORE)));
        drop(slow);
    }
}
