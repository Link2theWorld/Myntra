//! The line between the interface and the core. The interface waits, the core calls;
//! each address and each secret is good for one call.

mod admission;
mod line;
mod rules;
#[cfg(test)]
mod tests;

#[cfg(unix)]
mod unix;
#[cfg(unix)]
use unix as system;
#[cfg(windows)]
mod windows;
#[cfg(windows)]
use windows as system;

use std::collections::{BTreeMap, VecDeque};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

use tokio::sync::watch;
use tokio::time::timeout;

use crate::api::channel::{ChannelAddress, ChannelEvent, ChannelEventKind, SendOutcome};
use crate::base::{Failure, FailureKind, background};

use admission::{Door, News, Started, admit};
use line::{Held, Wire, carry};
use rules::{Inbox, OPENING, Outbox, Secret, locked};

static CHANNELS: Mutex<BTreeMap<u32, Arc<Channel>>> = Mutex::new(BTreeMap::new());

/// Room the interface was given and has not returned. It writes there without asking, so
/// nothing but its return may free it, least of all the end of the channel.
static ROOMS: Mutex<BTreeMap<i64, Vec<u8>>> = Mutex::new(BTreeMap::new());

pub async fn open() -> Result<ChannelAddress, Failure> {
    static IDS: AtomicU32 = AtomicU32::new(1);
    let secret = Secret::new()?;
    let (door, address) = timeout(OPENING, system::open_door())
        .await
        .map_err(|_| Failure::new(FailureKind::TimedOut, "channel.open-timed-out"))??;
    let opened = ChannelAddress {
        id: IDS.fetch_add(1, Ordering::Relaxed),
        address,
        secret: secret.reveal().to_owned(),
    };
    let channel = Arc::new(Channel::new(opened.id));
    locked(&CHANNELS).insert(opened.id, channel.clone());
    let news = channel.started.subscribe();
    background::spawn(async move {
        let ending = Ending(channel);
        let end = tokio::select! {
            biased;
            _ = told(&ending.0.hung_up) => None,
            end = ending.0.serve(door, secret, news) => end,
        };
        ending.0.end(end);
    });
    Ok(opened)
}

pub fn listen(id: u32, sink: impl Fn(ChannelEvent) -> bool + Send + 'static) {
    if let Some(channel) = find(id) {
        channel.listen(Box::new(sink));
    }
}

pub fn core_started(id: u32, pid: Option<u32>) {
    if let Some(channel) = find(id) {
        channel.started.send_replace(Some(Started { pid }));
    }
}

pub fn send(id: u32, body: Vec<u8>, urgent: bool) -> SendOutcome {
    match find(id) {
        Some(channel) => channel.outbox.send(body, urgent),
        None => SendOutcome::Closed,
    }
}

pub fn consumed(id: u32, bytes: u32) {
    if let Some(channel) = find(id) {
        channel.inbox.take(bytes as usize);
    }
}

/// Comes back when the core has been hung up on, whatever was on its way. Safe to repeat.
pub async fn close(id: u32) {
    if let Some(channel) = find(id) {
        channel.hung_up.send_replace(true);
        told(&channel.over).await;
        locked(&CHANNELS).remove(&id);
    }
}

/// The address of that much memory, which is still this side's.
pub fn room(id: u32, length: u32) -> Result<i64, SendOutcome> {
    let length = length as usize;
    let outcome = find(id).map_or(SendOutcome::Closed, |channel| {
        channel.outbox.outcome(length, false)
    });
    if outcome != SendOutcome::Accepted {
        return Err(outcome);
    }
    let room = vec![0; length];
    let address = room.as_ptr() as i64;
    locked(&ROOMS).insert(address, room);
    Ok(address)
}

pub fn send_filled(id: u32, address: i64, length: u32, urgent: bool) -> SendOutcome {
    match locked(&ROOMS).remove(&address) {
        Some(body) if body.len() == length as usize => send(id, body, urgent),
        _ => SendOutcome::Closed,
    }
}

fn find(id: u32) -> Option<Arc<Channel>> {
    locked(&CHANNELS).get(&id).cloned()
}

async fn told(what: &watch::Sender<bool>) {
    let _ = what.subscribe().wait_for(|is_so| *is_so).await;
}

type Sink = Box<dyn Fn(ChannelEvent) -> bool + Send>;

/// Who hears what happens.
enum Ear {
    /// The interface has not listened yet.
    Waiting(VecDeque<ChannelEvent>),
    Open(Sink),
    Over,
}

struct Channel {
    /// Also numbers the connection, because a channel never has a second one.
    id: u32,
    ear: Mutex<Ear>,
    inbox: Inbox,
    outbox: Outbox,
    started: watch::Sender<Option<Started>>,
    hung_up: watch::Sender<bool>,
    over: watch::Sender<bool>,
}

impl Channel {
    fn new(id: u32) -> Self {
        Self {
            id,
            ear: Mutex::new(Ear::Waiting(VecDeque::new())),
            inbox: Inbox::default(),
            outbox: Outbox::default(),
            started: watch::Sender::new(None),
            hung_up: watch::Sender::new(false),
            over: watch::Sender::new(false),
        }
    }

    async fn serve<D>(&self, mut door: D, secret: Secret, news: News) -> Option<Failure>
    where
        D: Door<Line: Wire>,
    {
        let admitted = match admit(&mut door, &secret, news).await {
            Ok(admitted) => admitted,
            Err(failure) => return Some(failure),
        };
        // Nobody else gets in, and the secret is worth nothing from here on.
        drop((door, secret));
        let line = Arc::new(Held(admitted.line));
        self.outbox.open(Box::new({
            let line = line.clone();
            move |pieces| line.0.put(pieces)
        }));
        self.say(ChannelEvent {
            pid: admitted.pid,
            ..self.event(ChannelEventKind::Connected)
        });
        carry(&line.0, admitted.early, &self.inbox, &self.outbox, |body| {
            self.say(ChannelEvent {
                body: Some(body),
                ..self.event(ChannelEventKind::Message)
            });
        })
        .await
    }

    fn end(&self, failure: Option<Failure>) {
        if let Some(failure) = &failure {
            log::warn!("the core's line ended: {failure}");
        }
        self.outbox.close();
        self.say(ChannelEvent {
            failure,
            ..self.event(ChannelEventKind::Closed)
        });
    }

    fn event(&self, kind: ChannelEventKind) -> ChannelEvent {
        ChannelEvent {
            kind,
            connection: self.id,
            pid: None,
            body: None,
            failure: None,
        }
    }

    fn listen(&self, sink: Sink) {
        let mut ear = locked(&self.ear);
        let missed = match &mut *ear {
            Ear::Waiting(missed) => std::mem::take(missed),
            Ear::Open(_) => VecDeque::new(),
            Ear::Over => return,
        };
        *ear = Ear::Open(sink);
        for event in missed {
            self.tell(&mut ear, event);
        }
    }

    fn say(&self, event: ChannelEvent) {
        self.tell(&mut locked(&self.ear), event);
    }

    /// An interface that is gone takes the line with it, and the core leaves by itself.
    fn tell(&self, ear: &mut Ear, event: ChannelEvent) {
        let is_last = event.kind == ChannelEventKind::Closed;
        match ear {
            Ear::Waiting(missed) => return missed.push_back(event),
            Ear::Open(sink) => {
                if sink(event) && !is_last {
                    return;
                }
            }
            Ear::Over => return,
        }
        *ear = Ear::Over;
        self.hung_up.send_replace(true);
        locked(&CHANNELS).remove(&self.id);
    }
}

/// Whoever closes the channel waits for this, even if serving it went wrong.
struct Ending(Arc<Channel>);

impl Drop for Ending {
    fn drop(&mut self) {
        self.0.outbox.close();
        self.0.over.send_replace(true);
    }
}
