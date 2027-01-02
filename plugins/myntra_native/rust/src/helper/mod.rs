//! Questions for the Helper. Each has a connection of its own, and not a byte goes out
//! before it is known that the Helper is at the other end: starting the core tells it a
//! secret.

mod http;

#[cfg(unix)]
mod unix;
#[cfg(unix)]
use unix as system;
#[cfg(windows)]
mod windows;
#[cfg(windows)]
use windows as system;

use std::collections::{HashMap, VecDeque};
use std::sync::{Mutex, PoisonError};
use std::time::Duration;

use tokio::io::{AsyncRead, AsyncWrite, AsyncWriteExt};
use tokio::sync::oneshot;
use tokio::time::timeout;

use crate::api::helper::{HelperReply, HelperRequest};
use crate::base::{Failure, FailureKind};

static CALLS: Mutex<Option<Calls>> = Mutex::new(None);

#[derive(Default)]
struct Calls {
    /// The way out of each one that is on its way, by its ticket.
    running: HashMap<u32, oneshot::Sender<()>>,
    /// The interface can change its mind before the call has come this far.
    cancelled: VecDeque<u32>,
}

impl Calls {
    fn begin(&mut self, ticket: u32) -> Option<oneshot::Receiver<()>> {
        if let Some(at) = self.cancelled.iter().position(|other| *other == ticket) {
            self.cancelled.remove(at);
            return None;
        }
        let (cancel, cancelled) = oneshot::channel();
        self.running.insert(ticket, cancel);
        Some(cancelled)
    }

    fn cancel(&mut self, ticket: u32) {
        const REMEMBERED: usize = 32;
        if let Some(cancel) = self.running.remove(&ticket) {
            let _ = cancel.send(());
            return;
        }
        if self.cancelled.len() == REMEMBERED {
            self.cancelled.pop_front();
        }
        self.cancelled.push_back(ticket);
    }
}

fn calls<T>(act: impl FnOnce(&mut Calls) -> T) -> T {
    let mut calls = CALLS.lock().unwrap_or_else(PoisonError::into_inner);
    act(calls.get_or_insert_default())
}

pub async fn send(request: HelperRequest) -> Result<HelperReply, Failure> {
    /// Also when the call is dropped halfway.
    struct Running(u32);
    impl Drop for Running {
        fn drop(&mut self) {
            calls(|calls| calls.running.remove(&self.0));
        }
    }

    let cancelled = || Failure::closed("helper.cancelled");
    let cancel = calls(|calls| calls.begin(request.ticket)).ok_or_else(cancelled)?;
    let _running = Running(request.ticket);
    tokio::select! {
        biased;
        // Dropping the exchange closes the connection, and the Helper sees it go.
        Ok(()) = cancel => Err(cancelled()),
        reply = ask(&request, system::reach()) => reply,
    }
}

/// One that has ended and only waits to be collected is not.
pub fn is_running(pid: u32) -> bool {
    pid != 0 && system::is_running(pid)
}

pub fn cancel(ticket: u32) {
    calls(|calls| calls.cancel(ticket));
}

async fn ask<L>(
    request: &HelperRequest,
    reach: impl Future<Output = Result<L, Failure>>,
) -> Result<HelperReply, Failure>
where
    L: AsyncRead + AsyncWrite + Unpin,
{
    let asked = http::request(&request.method, &request.path, request.body.as_deref())?;
    let limit = |milliseconds: u32| Duration::from_millis(milliseconds.into());
    let too_slow = |code| move |_| Failure::new(FailureKind::TimedOut, code);
    let mut line = timeout(limit(request.connect_ms), reach)
        .await
        .map_err(too_slow("helper.connect-timed-out"))??;
    let answer = timeout(limit(request.reply_ms), async {
        let written = line.write_all(&asked).await;
        // The Helper may refuse before it has read everything.
        match (
            http::answer(&mut line, request.method == "HEAD").await,
            written,
        ) {
            (Err(_), Err(error)) => Err(http::broken(&error)),
            (answer, _) => answer,
        }
    })
    .await
    .map_err(too_slow("helper.timed-out"))??;
    Ok(HelperReply {
        status: answer.status,
        protocol: answer.protocol,
        body: String::from_utf8(answer.body)
            .map_err(|_| Failure::new(FailureKind::Invalid, "helper.not-text"))?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::{Command, id};
    use tokio::io::{AsyncReadExt, DuplexStream, duplex};
    use tokio::time::{Instant, sleep};

    fn request(ticket: u32, body: Option<&str>) -> HelperRequest {
        HelperRequest {
            ticket,
            method: "POST".into(),
            path: "/start".into(),
            body: body.map(str::to_owned),
            connect_ms: 300,
            reply_ms: 2_000,
        }
    }

    async fn answered(raw: &'static [u8]) -> Result<HelperReply, Failure> {
        let (here, mut there) = duplex(4096);
        let helper = async {
            let mut asked = vec![0; 4096];
            let read = there.read(&mut asked).await.unwrap();
            there.write_all(raw).await.unwrap();
            drop(there);
            String::from_utf8(asked[..read].to_vec()).unwrap()
        };
        let request = request(0, Some("{}"));
        let (reply, asked) = tokio::join!(ask(&request, async { Ok(here) }), helper);
        assert!(asked.starts_with("POST /start HTTP/1.1\r\n") && asked.ends_with("\r\n\r\n{}"));
        reply
    }

    #[tokio::test]
    async fn an_answer_is_passed_on_whatever_its_status() {
        let refused = answered(
            b"HTTP/1.1 409 Conflict\r\nx-flclash-helper-protocol: 9\r\n\
              Content-Length: 12\r\n\r\n{\"code\":\"a\"}",
        );
        let refused = refused.await.unwrap();
        assert_eq!(refused.status, 409);
        assert_eq!(refused.protocol.as_deref(), Some("9"));
        assert_eq!(refused.body, r#"{"code":"a"}"#);
        let odd = answered(b"HTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\n\xff").await;
        assert_eq!(odd.err().unwrap().code, "helper.not-text");
        assert_eq!(answered(b"").await.err().unwrap().code, "helper.hung-up");
    }

    /// Reaching the Helper and waiting for it are two things, each with its own time.
    #[tokio::test(start_paused = true)]
    async fn each_step_has_a_limit_of_its_own() {
        let begin = Instant::now();
        let never = std::future::pending::<Result<DuplexStream, _>>();
        let failure = ask(&request(0, None), never).await.err().unwrap();
        assert_eq!(failure.code, "helper.connect-timed-out");
        assert_eq!(begin.elapsed(), Duration::from_millis(300));

        let begin = Instant::now();
        let (here, _there) = duplex(4096);
        let slow = async {
            sleep(Duration::from_millis(299)).await;
            Ok(here)
        };
        let failure = ask(&request(0, None), slow).await.err().unwrap();
        assert_eq!(failure.code, "helper.timed-out");
        assert_eq!(begin.elapsed(), Duration::from_millis(2_299));
    }

    #[tokio::test]
    async fn a_call_that_cannot_be_made_reaches_nobody() {
        let mut odd = request(0, None);
        odd.path = "/start\r\nOrigin: x".into();
        let failure = ask::<DuplexStream>(&odd, async { panic!("reached") }).await;
        assert_eq!(failure.err().unwrap().code, "helper.bad-request");
    }

    #[tokio::test]
    async fn nothing_that_goes_wrong_repeats_the_secret() {
        let secret = "0123456789abcdef0123456789abcdef";
        let (here, there) = duplex(16);
        drop(there);
        let request = request(0, Some(secret));
        let failure = ask(&request, async { Ok(here) }).await.err().unwrap();
        assert!(!format!("{failure} {failure:?}").contains(secret));
    }

    #[test]
    fn a_process_that_has_ended_is_not_running_before_anybody_collects_it() {
        assert!(is_running(id()));
        assert!(!is_running(0) && !is_running(0x7fff_fff0));
        let of_the_administrator = if cfg!(windows) { 4 } else { 1 };
        assert!(is_running(of_the_administrator));

        let mut ended = Command::new(if cfg!(windows) { "whoami" } else { "true" });
        let mut ended = ended.stdout(std::process::Stdio::null()).spawn().unwrap();
        let end = std::time::Instant::now() + Duration::from_secs(10);
        while is_running(ended.id()) {
            assert!(std::time::Instant::now() < end);
            std::thread::sleep(Duration::from_millis(5));
        }
        assert!(ended.wait().unwrap().success());
    }

    #[test]
    fn a_call_can_be_cancelled_before_and_while_it_runs() {
        let mut calls = Calls::default();
        calls.cancel(1);
        assert!(calls.begin(1).is_none());
        assert!(calls.begin(1).is_some(), "once only");

        let mut cancelled = calls.begin(2).unwrap();
        assert!(cancelled.try_recv().is_err());
        calls.cancel(2);
        assert_eq!(cancelled.try_recv(), Ok(()));

        for ticket in 10..1_000 {
            calls.cancel(ticket);
        }
        assert!(calls.cancelled.len() <= 32);
    }
}
