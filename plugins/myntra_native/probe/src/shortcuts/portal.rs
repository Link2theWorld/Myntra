//! A portal that does as it is told, on the real bus, and a stage that thinks it is on
//! Wayland.

use std::collections::HashMap;
use std::future::poll_fn;
use std::pin::Pin;
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Mutex};
use std::task::Poll;
use std::thread::{JoinHandle, sleep};
use std::time::Duration;

use serde_json::{Value, json};
use tokio::runtime::Builder;
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel};
use zbus::export::futures_core::Stream;
use zbus::message::Type;
use zbus::{Connection, Message, MessageStream, OwnedObjectPath, OwnedVariant, Variant};

use super::{S, USUAL, V, apply, check, heard, hotkey, press, problems, sleeps_of};
use crate::stage::Stage;

const PORTAL: &str = "org.freedesktop.portal.Desktop";
const PATH: &str = "/org/freedesktop/portal/desktop";
const SHORTCUTS: &str = "org.freedesktop.portal.GlobalShortcuts";
const REQUEST: &str = "org.freedesktop.portal.Request";
const SOON: Duration = Duration::from_secs(5);

type Options = HashMap<String, OwnedVariant>;
type Details = HashMap<&'static str, Variant<'static>>;

#[derive(Clone, Copy, PartialEq)]
enum Answer {
    /// With this code.
    Yes(u32),
    No(u32),
    /// The user is still thinking.
    Nothing,
}

const YES: Answer = Answer::Yes(0);
const NO: Answer = Answer::No(1);
const YES_IN_GNOME_48: Answer = Answer::Yes(2);
const NO_IN_GNOME: Answer = Answer::No(2);

type Session = Arc<Mutex<Option<(String, String)>>>;
type Work = Box<dyn FnOnce(Connection) -> Pin<Box<dyn Future<Output = zbus::Result<()>>>> + Send>;

/// It lives on a thread of its own, and tells here what it was asked. Without `orders`
/// it ends.
struct Portal {
    orders: UnboundedSender<Work>,
    thread: JoinHandle<()>,
    asked: Receiver<Value>,
    done: Receiver<()>,
    /// The session, and the request that its hotkeys came with.
    session: Session,
}

impl Portal {
    fn start(answer: Answer) -> Self {
        let (orders, mut ordered) = unbounded_channel::<Work>();
        let (ready, started) = channel();
        let (sender, asked) = channel();
        let (finished, done) = channel();
        let session = Session::default();
        let into = session.clone();
        let thread = std::thread::spawn(move || {
            let runtime = Builder::new_current_thread().enable_all().build();
            runtime.expect("a runtime").block_on(async move {
                let mut messages = zbus::connection::Builder::session()
                    .name(PORTAL)
                    .replace_existing_names(true)
                    .build_message_stream()
                    .await
                    .expect("nobody else is the portal");
                let bus = Connection::from(&messages);
                ready.send(()).expect("somebody waits for it");
                loop {
                    match next(&mut messages, &mut ordered).await {
                        Next::Message(message) => {
                            if message.message_type() == Type::MethodCall {
                                let about = reply(&bus, &message, answer, &into).await;
                                let _ = sender.send(about.expect("an answer"));
                            }
                        }
                        Next::Order(work) => {
                            work(bus.clone()).await.expect("it is said");
                            let _ = finished.send(());
                        }
                        Next::End => break,
                    }
                }
                drop(messages);
                let _ = bus.close().await;
            });
        });
        started.recv_timeout(SOON).expect("the portal");
        Self {
            orders,
            thread,
            asked,
            done,
            session,
        }
    }

    /// What it was asked next, by that name.
    fn asked(&self, what: &str) -> Value {
        loop {
            let asked = self.asked.recv_timeout(SOON);
            let asked = asked.unwrap_or_else(|_| panic!("nobody asked for {what}"));
            if asked["what"] == what {
                return asked;
            }
        }
    }

    fn was_asked_to_bind(&self) -> bool {
        self.asked
            .try_iter()
            .any(|asked| asked["what"] == "BindShortcuts")
    }

    fn session(&self) -> (String, String) {
        let session = self.session.lock().expect("the session");
        session.clone().expect("a session")
    }

    fn say<B>(&self, interface: &'static str, path: &str, signal: &'static str, body: B)
    where
        B: zbus::export::serde::Serialize + zbus::zvariant::DynamicType + Send + 'static,
    {
        let path = path.to_owned();
        let work: Work = Box::new(move |bus| {
            Box::pin(async move {
                bus.emit_signal(None::<&str>, path.as_str(), interface, signal, &body)
                    .await
            })
        });
        assert!(self.orders.send(work).is_ok(), "the portal is there");
        self.done.recv_timeout(SOON).expect("it is said");
    }

    fn press(&self, id: &str, is_down: bool) {
        let session = OwnedObjectPath::try_from(self.session().0).expect("a path");
        let details = Details::from([("activation_token", "a-token".into())]);
        let signal = if is_down { "Activated" } else { "Deactivated" };
        self.say(
            SHORTCUTS,
            PATH,
            signal,
            (session, id.to_owned(), 1u64, details),
        );
    }

    /// As when the user has made up their mind.
    fn answer(&self, keys: &[(&str, &str)]) {
        self.say(REQUEST, &self.session().1, "Response", (0u32, shown(keys)));
    }

    fn change(&self, keys: &[(&str, &str)]) {
        let session = OwnedObjectPath::try_from(self.session().0).expect("a path");
        self.say(SHORTCUTS, PATH, "ShortcutsChanged", (session, list(keys)));
    }

    fn end(self) {
        drop(self.orders);
        self.thread.join().expect("the end");
    }
}

enum Next {
    Message(Message),
    Order(Work),
    End,
}

async fn next(messages: &mut MessageStream, orders: &mut UnboundedReceiver<Work>) -> Next {
    poll_fn(|context| {
        if let Poll::Ready(order) = orders.poll_recv(context) {
            return Poll::Ready(order.map_or(Next::End, Next::Order));
        }
        Stream::poll_next(Pin::new(messages), context).map(|message| match message {
            Some(Ok(message)) => Next::Message(message),
            _ => Next::End,
        })
    })
    .await
}

fn list(keys: &[(&str, &str)]) -> Vec<(String, Details)> {
    keys.iter()
        .map(|(id, keys)| {
            let about = Details::from([("trigger_description", (*keys).to_owned().into())]);
            ((*id).to_owned(), about)
        })
        .collect()
}

fn shown(keys: &[(&str, &str)]) -> Details {
    Details::from([("shortcuts", Variant::from(list(keys)))])
}

async fn reply(
    bus: &Connection,
    message: &Message,
    answer: Answer,
    last: &Session,
) -> zbus::Result<Value> {
    let header = message.header();
    let member = header
        .member()
        .map(|name| name.to_string())
        .unwrap_or_default();
    let sender = header
        .sender()
        .map(|name| name.to_string())
        .unwrap_or_default();
    let sender = sender.trim_start_matches(':').replace('.', "_");
    let token = |options: &Options, name: &str| -> String {
        let token = options.get(name).and_then(|token| token.try_clone().ok());
        token
            .and_then(|token| token.try_into().ok())
            .unwrap_or_default()
    };
    let body = message.body();
    match member.as_str() {
        "Register" => {
            let (name, _): (String, Options) = body.deserialize()?;
            bus.reply(&header, &()).await?;
            Ok(json!({"what": member, "name": name}))
        }
        "CreateSession" => {
            let options: Options = body.deserialize()?;
            let request = format!(
                "{PATH}/request/{sender}/{}",
                token(&options, "handle_token")
            );
            let session = token(&options, "session_handle_token");
            let session = format!("{PATH}/session/{sender}/{session}");
            bus.reply(&header, &zbus::ObjectPath::try_from(request.as_str())?)
                .await?;
            let found = Details::from([("session_handle", session.into())]);
            bus.emit_signal(
                None::<&str>,
                request.as_str(),
                REQUEST,
                "Response",
                &(0u32, found),
            )
            .await?;
            Ok(json!({"what": member}))
        }
        "BindShortcuts" => {
            let (session, wanted, _, options): (
                OwnedObjectPath,
                Vec<(String, Options)>,
                String,
                Options,
            ) = body.deserialize()?;
            let request = format!(
                "{PATH}/request/{sender}/{}",
                token(&options, "handle_token")
            );
            bus.reply(&header, &zbus::ObjectPath::try_from(request.as_str())?)
                .await?;
            let triggers: Vec<_> = wanted
                .iter()
                .map(|(id, about)| {
                    (
                        id.as_str(),
                        token(about, "preferred_trigger"),
                        token(about, "description"),
                    )
                })
                .collect();
            let asked = json!({"what": member, "wanted": triggers});
            *last.lock().expect("the session") = Some((session.to_string(), request.clone()));
            let keys: Vec<_> = wanted
                .iter()
                .map(|(id, _)| (id.as_str(), "Ctrl+Alt+X"))
                .collect();
            let response = match answer {
                Answer::Yes(code) => (code, shown(&keys)),
                Answer::No(code) => (code, Details::new()),
                Answer::Nothing => return Ok(asked),
            };
            bus.emit_signal(
                None::<&str>,
                request.as_str(),
                REQUEST,
                "Response",
                &response,
            )
            .await?;
            Ok(asked)
        }
        "Close" => {
            bus.reply(&header, &()).await?;
            Ok(json!({"what": member}))
        }
        _ => {
            bus.reply_error(&header, "org.freedesktop.DBus.Error.UnknownMethod", &member)
                .await?;
            Ok(json!({"what": "nothing we know"}))
        }
    }
}

const SESSION_TYPE: &str = "XDG_SESSION_TYPE";

fn stage_on_wayland() -> Stage {
    // SAFETY: nothing else in this program looks at the environment meanwhile.
    unsafe { std::env::set_var(SESSION_TYPE, "wayland") };
    let mut stage = Stage::open(&[]);
    // SAFETY: as above.
    unsafe { std::env::remove_var(SESSION_TYPE) };
    stage.ask("shortcuts.listen").expect("a listener");
    stage
}

fn both() -> [Value; 2] {
    [hotkey("view", V, USUAL), hotkey("start", S, USUAL)]
}

pub fn says_yes() {
    let portal = Portal::start(YES);
    let mut stage = stage_on_wayland();
    let results = apply(&mut stage, &both());
    assert_eq!(problems(&results), [None, None]);
    assert_eq!(results[0]["shownAs"], "Ctrl+Alt+X");
    assert_eq!(
        portal.asked("Register")["name"],
        "io.github.link2theworld.myntra.stage"
    );
    let wanted = portal.asked("BindShortcuts")["wanted"].clone();
    assert_eq!(
        wanted,
        json!([
            ["view", "CTRL+ALT+v", "view"],
            ["start", "CTRL+ALT+s", "start"]
        ])
    );

    portal.press("view", true);
    for _ in 0..30 {
        sleep(Duration::from_millis(40));
        portal.press("view", true);
    }
    portal.press("view", false);
    portal.press("start", true);
    portal.press("nobody", true);
    assert_eq!(heard(&mut stage), ["view", "start"]);

    let other_keys = [hotkey("view", S, USUAL), hotkey("start", V, USUAL)];
    assert_eq!(problems(&apply(&mut stage, &other_keys)), [None, None]);
    assert!(!portal.was_asked_to_bind(), "the keys are the user's now");
    assert_eq!(check(&mut stage, &both()[0]), Value::Null);

    portal.change(&[("view", "Ctrl+Alt+Y"), ("start", "")]);
    sleep(Duration::from_millis(200));
    let results = apply(&mut stage, &both());
    assert_eq!(results[0]["shownAs"], "Ctrl+Alt+Y");
    assert_eq!(problems(&results), [None, Some("needsConsent")]);

    let only = [hotkey("view", V, USUAL)];
    assert_eq!(problems(&apply(&mut stage, &only)), [None]);
    portal.asked("Close");
    assert_eq!(portal.asked("BindShortcuts")["wanted"][0][0], "view");
    assert!(apply(&mut stage, &[]).is_empty());
    portal.asked("Close");
    portal.end();
}

pub fn says_no() {
    for answer in [NO, NO_IN_GNOME] {
        let portal = Portal::start(answer);
        let mut stage = stage_on_wayland();
        for _ in 0..3 {
            let results = apply(&mut stage, &both());
            assert_eq!(problems(&results), [Some("needsConsent"); 2]);
            assert_eq!(results[0]["osCode"], 1);
        }
        portal.asked("BindShortcuts");
        assert!(!portal.was_asked_to_bind(), "the user was asked again");
        apply(&mut stage, &[]);
        apply(&mut stage, &both());
        portal.asked("BindShortcuts");
        portal.end();
    }
}

pub fn takes_time() {
    let portal = Portal::start(Answer::Nothing);
    let mut stage = stage_on_wayland();
    let results = apply(&mut stage, &both());
    assert_eq!(problems(&results), [Some("needsConsent"); 2]);
    assert_eq!(results[0]["osCode"], Value::Null);
    portal.answer(&[("view", "Ctrl+Alt+V"), ("start", "Ctrl+Alt+S")]);
    sleep(Duration::from_millis(200));
    assert_eq!(problems(&apply(&mut stage, &both())), [None, None]);
    portal.asked("BindShortcuts");
    assert!(!portal.was_asked_to_bind());
    portal.press("view", true);
    assert_eq!(heard(&mut stage), ["view"]);
    portal.end();
}

pub fn goes_away() {
    let portal = Portal::start(YES);
    let mut stage = stage_on_wayland();
    assert_eq!(problems(&apply(&mut stage, &both())), [None, None]);
    portal.end();
    sleep(Duration::from_millis(300));
    let portal = Portal::start(YES_IN_GNOME_48);
    portal.asked("BindShortcuts");
    sleep(Duration::from_millis(300));
    portal.press("start", true);
    assert_eq!(heard(&mut stage), ["start"]);
    let (session, _) = portal.session();
    portal.say("org.freedesktop.portal.Session", &session, "Closed", ());
    portal.asked("BindShortcuts");
    assert_eq!(problems(&apply(&mut stage, &both())), [None, None]);
    portal.end();
}

/// The real one starts when it is called, finds no desktop it knows, and has no hotkeys.
pub fn is_missing() {
    let mut stage = stage_on_wayland();
    let has_answered = |results: Vec<Value>| problems(&results) == [Some("desktopUnsupported"); 2];
    let patience = 0..30;
    assert!(
        patience
            .into_iter()
            .any(|_| has_answered(apply(&mut stage, &both())))
    );
    press(V, USUAL);
    assert_eq!(heard(&mut stage), [""; 0]);
    let portal = Portal::start(YES);
    assert_eq!(problems(&apply(&mut stage, &both())), [None, None]);
    portal.end();
}

pub fn is_quiet() {
    let portal = Portal::start(YES);
    let mut stage = stage_on_wayland();
    assert_eq!(problems(&apply(&mut stage, &both())), [None, None]);
    sleep(Duration::from_secs(12));
    let before = sleeps_of(stage.pid());
    sleep(Duration::from_secs(10));
    let after = sleeps_of(stage.pid());
    println!("  {before:?}, and 10 seconds later {after:?}");
    assert_eq!(before, after);
    portal.end();
}
