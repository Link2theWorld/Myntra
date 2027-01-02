//! One conversation with the portal, over a connection of its own: with that gone, so
//! are our hotkeys.

use std::collections::HashMap;
use std::num::NonZeroUsize;
use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use futures_util::StreamExt;
use zbus::message::Type;
use zbus::{
    Connection, DBusError, Message, MessageStream, ObjectPath, OwnedObjectPath, OwnedVariant,
    Variant,
};

use super::super::pressed;
use super::portal::{Outcome, Wish};
use crate::base::edition;

const BUS: &str = "org.freedesktop.DBus";
const PORTAL: &str = "org.freedesktop.portal.Desktop";
const PATH: &str = "/org/freedesktop/portal/desktop";
const SHORTCUTS: &str = "org.freedesktop.portal.GlobalShortcuts";
const REQUEST: &str = "org.freedesktop.portal.Request";
const SESSION: &str = "org.freedesktop.portal.Session";
const REGISTRY: &str = "org.freedesktop.host.portal.Registry";

const PATIENCE: Duration = Duration::from_secs(20);
/// Longer than any keyboard waits before it repeats a key that is held.
const STILL_HELD: Duration = Duration::from_secs(1);
const ROOM: NonZeroUsize = NonZeroUsize::new(256).expect("not zero");

static ACTIVATION_TOKEN: Mutex<Option<String>> = Mutex::new(None);

fn activation_token() -> MutexGuard<'static, Option<String>> {
    ACTIVATION_TOKEN
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
}

/// What came with the last press, for the window to come to the front with. Good once.
pub fn take_activation_token() -> Option<String> {
    activation_token().take()
}

#[derive(Debug)]
pub enum End {
    /// As the desktop wants it, so asking again would be a nuisance.
    Final(Outcome),
    Lost,
}

type Options = HashMap<&'static str, Variant<'static>>;
type Details = HashMap<String, OwnedVariant>;

pub struct Talk {
    connection: Connection,
    messages: MessageStream,
    session: Option<OwnedObjectPath>,
}

impl Talk {
    pub async fn open() -> zbus::Result<Self> {
        let messages = zbus::connection::Builder::session()
            .method_timeout(PATIENCE)
            .max_queued(ROOM)
            .build_message_stream()
            .await?;
        let connection = Connection::from(&messages);
        for rule in [
            format!("sender='{PORTAL}',interface='{REQUEST}'"),
            format!("sender='{PORTAL}',interface='{SESSION}'"),
            format!("sender='{PORTAL}',interface='{SHORTCUTS}'"),
            format!("sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{PORTAL}'"),
        ] {
            let rule = format!("type='signal',{rule}");
            let bus = "/org/freedesktop/DBus";
            connection
                .call_method(Some(BUS), bus, Some(BUS), "AddMatch", &rule)
                .await?;
        }
        Ok(Self {
            connection,
            messages,
            session: None,
        })
    }

    /// The next conversation may want the same keys, so this one is really over after it.
    pub async fn close(self) {
        if let Some(session) = self.session {
            let closed = self
                .connection
                .call_method(Some(PORTAL), &session, Some(SESSION), "Close", &())
                .await;
            if let Err(error) = closed {
                log::info!("the session was gone already: {error}");
            }
        }
        drop(self.messages);
        if let Err(error) = self.connection.close().await {
            log::info!("the connection was gone already: {error}");
        }
    }

    /// Until something ends it. `bound` hears what the keys are, and of each change.
    pub async fn hold(
        &mut self,
        wishes: &[Wish],
        mut bound: impl FnMut(HashMap<String, String>),
    ) -> End {
        let held = async {
            self.introduce().await;
            let session = match self.start().await? {
                Ok(session) => session,
                Err(end) => return Ok(end),
            };
            match self.bind(&session, wishes).await? {
                Ok(keys) => bound(keys),
                Err(end) => return Ok(end),
            }
            self.hear(&session, wishes, bound).await?;
            Ok(End::Lost)
        };
        held.await.unwrap_or_else(|error| end_of(&error))
    }

    /// A desktop that only knows programs from a store learns here which one we are.
    /// Older ones cannot be told and do not ask.
    async fn introduce(&self) {
        let Ok(edition) = edition::chosen() else {
            return;
        };
        let about = (edition.app_id(), Options::new());
        let told = self
            .connection
            .call_method(Some(PORTAL), PATH, Some(REGISTRY), "Register", &about)
            .await;
        if let Err(error) = told {
            log::info!("the portal does not know us by name: {error}");
        }
    }

    async fn start(&mut self) -> zbus::Result<Result<OwnedObjectPath, End>> {
        let options = Options::from([
            ("handle_token", "myntra_session".into()),
            ("session_handle_token", "myntra".into()),
        ]);
        let found = match self.ask("CreateSession", &(options,)).await? {
            Some((0, found)) => found,
            Some((code, _)) => {
                let code = i32::try_from(code).ok();
                return Ok(Err(End::Final(Outcome::Failed(code))));
            }
            None => return Ok(Err(End::Lost)),
        };
        let session = text(&found, "session_handle").unwrap_or_default();
        let session = OwnedObjectPath::try_from(session)?;
        self.session = Some(session.clone());
        Ok(Ok(session))
    }

    async fn bind(
        &mut self,
        session: &OwnedObjectPath,
        wishes: &[Wish],
    ) -> zbus::Result<Result<HashMap<String, String>, End>> {
        let wishes: Vec<(&str, Options)> = wishes
            .iter()
            .map(|wish| {
                let mut about = Options::from([("description", wish.description.clone().into())]);
                if let Some(trigger) = &wish.trigger {
                    about.insert("preferred_trigger", trigger.clone().into());
                }
                (wish.id.as_str(), about)
            })
            .collect();
        let options = Options::from([("handle_token", "myntra_bind".into())]);
        let about = (session, wishes, "", options);
        let Some((_, mut found)) = self.ask("BindShortcuts", &about).await? else {
            return Ok(Err(End::Lost));
        };
        // The code says little: GNOME has the one for a failure when the user says no,
        // and GNOME 48 also when they say yes.
        Ok(match found.remove("shortcuts") {
            Some(shortcuts) => Ok(keys_of(Vec::<(String, Details)>::try_from(shortcuts)?)),
            None => Err(End::Final(Outcome::Refused)),
        })
    }

    async fn hear(
        &mut self,
        session: &OwnedObjectPath,
        wishes: &[Wish],
        mut bound: impl FnMut(HashMap<String, String>),
    ) -> zbus::Result<()> {
        let mut held = HashMap::new();
        while let Some(message) = self.messages.next().await {
            let message = message?;
            if is_over(&message, session) {
                break;
            }
            let body = message.body();
            match signal(&message) {
                Some((SHORTCUTS, "Activated")) => {
                    let (from, id, _, details): (ObjectPath<'_>, String, u64, Details) =
                        body.deserialize()?;
                    let wish = wishes.iter().find(|wish| wish.id == id);
                    if let Some(wish) = wish.filter(|_| from == **session)
                        && is_new_press(&mut held, &id, Instant::now())
                    {
                        *activation_token() = text(&details, "activation_token");
                        pressed((id, wish.runs));
                    }
                }
                Some((SHORTCUTS, "Deactivated")) => {
                    let (_, id, _, _): (ObjectPath<'_>, String, u64, Details) =
                        body.deserialize()?;
                    held.remove(&id);
                }
                Some((SHORTCUTS, "ShortcutsChanged")) => {
                    let (from, now): (ObjectPath<'_>, Vec<(String, Details)>) =
                        body.deserialize()?;
                    if from == **session {
                        bound(keys_of(now));
                    }
                }
                _ => {}
            }
        }
        Ok(())
    }

    /// Comes back when the portal has the answer, which can take until the user has
    /// decided.
    async fn ask<B>(&mut self, what: &str, about: &B) -> zbus::Result<Option<(u32, Details)>>
    where
        B: serde::Serialize + zbus::zvariant::DynamicType,
    {
        let request: OwnedObjectPath = self
            .connection
            .call_method(Some(PORTAL), PATH, Some(SHORTCUTS), what, about)
            .await?
            .body()
            .deserialize()?;
        while let Some(message) = self.messages.next().await {
            let message = message?;
            if is_over(&message, &request) {
                break;
            }
            let is_ours = message
                .header()
                .path()
                .is_some_and(|path| *path == *request);
            if is_ours && signal(&message) == Some((REQUEST, "Response")) {
                let (code, details): (u32, Details) = message.body().deserialize()?;
                return Ok(Some((code, details)));
            }
        }
        Ok(None)
    }
}

fn end_of(error: &zbus::Error) -> End {
    let name = match error {
        zbus::Error::MethodError(name, _, _) => name.to_string(),
        zbus::Error::FDO(error) => error.name().to_string(),
        _ => String::new(),
    };
    let is_one_of = |names: &[&str]| names.iter().any(|known| name.contains(known));
    if is_one_of(&MISSING) {
        log::info!("there is no portal for hotkeys: {error}");
        End::Final(Outcome::Unsupported)
    } else if name.is_empty() || is_one_of(&GONE) {
        log::warn!("the portal is gone: {error}");
        End::Lost
    } else {
        log::warn!("the portal will not have it: {error}");
        End::Final(Outcome::Failed(None))
    }
}

const MISSING: [&str; 6] = [
    "ServiceUnknown",
    "UnknownInterface",
    "UnknownMethod",
    "UnknownObject",
    "NameHasNoOwner",
    "Spawn.",
];
const GONE: [&str; 5] = ["NoReply", "Timeout", "TimedOut", "Disconnected", "ZBus"];

fn signal(message: &Message) -> Option<(&'static str, &'static str)> {
    const KNOWN: [(&str, &str); 6] = [
        (REQUEST, "Response"),
        (SESSION, "Closed"),
        (SHORTCUTS, "Activated"),
        (SHORTCUTS, "Deactivated"),
        (SHORTCUTS, "ShortcutsChanged"),
        (BUS, "NameOwnerChanged"),
    ];
    let header = message.header();
    let (interface, member) = (header.interface()?, header.member()?);
    KNOWN.into_iter().find(|known| {
        message.message_type() == Type::Signal && (interface.as_str(), member.as_str()) == *known
    })
}

/// Whether the session is closed, or the portal is another one now.
fn is_over(message: &Message, session: &OwnedObjectPath) -> bool {
    match signal(message) {
        Some((SESSION, "Closed")) => message
            .header()
            .path()
            .is_some_and(|path| *path == **session),
        Some((BUS, "NameOwnerChanged")) => {
            let names: zbus::Result<(String, String, String)> = message.body().deserialize();
            // It had one before, so this is not the start that we have just asked for.
            names.is_ok_and(|(_, before, _)| !before.is_empty())
        }
        _ => false,
    }
}

fn text(details: &Details, name: &str) -> Option<String> {
    String::try_from(details.get(name)?.try_clone().ok()?).ok()
}

fn keys_of(shortcuts: Vec<(String, Details)>) -> HashMap<String, String> {
    shortcuts
        .into_iter()
        .map(|(id, details)| {
            let keys = text(&details, "trigger_description").unwrap_or_default();
            (id, as_printed(keys))
        })
        .collect()
}

/// KDE says `Ctrl+Alt+V`, and GNOME `Press <Control><Alt>v` in the user's language.
fn as_printed(keys: String) -> String {
    let Some((_, mut rest)) = keys.split_once('<') else {
        return keys;
    };
    let mut printed = String::new();
    while let Some((modifier, after)) = rest.split_once('>') {
        printed.push_str(match modifier {
            "Control" | "Primary" => "Ctrl",
            modifier => modifier,
        });
        printed.push('+');
        rest = after.trim_start_matches('<');
    }
    let mut signs = rest.trim().chars();
    match (signs.next(), signs.next()) {
        (Some(letter), None) => printed.extend(letter.to_uppercase()),
        _ => printed.push_str(rest.trim()),
    }
    printed
}

/// Some desktops say it again and again while the keys are held, and a release can get
/// lost.
fn is_new_press(held: &mut HashMap<String, Instant>, id: &str, now: Instant) -> bool {
    match held.insert(id.to_owned(), now) {
        Some(last) => now.duration_since(last) > STILL_HELD,
        None => true,
    }
}

#[cfg(test)]
mod tests {
    use zbus::fdo;

    use super::*;

    #[test]
    fn a_portal_that_is_not_there_is_not_waited_for() {
        let of = |error: fdo::Error| end_of(&error.into());
        for missing in [
            fdo::Error::ServiceUnknown(String::new()),
            fdo::Error::UnknownMethod(String::new()),
            fdo::Error::SpawnChildExited(String::new()),
        ] {
            assert!(matches!(of(missing), End::Final(Outcome::Unsupported)));
        }
        for gone in [
            fdo::Error::NoReply(String::new()),
            fdo::Error::Disconnected(String::new()),
            fdo::Error::ZBus(zbus::Error::InvalidReply),
        ] {
            assert!(matches!(of(gone), End::Lost));
        }
        let refused = fdo::Error::AccessDenied(String::new());
        assert!(matches!(of(refused), End::Final(Outcome::Failed(None))));
    }

    #[test]
    fn keys_are_shown_as_on_every_other_desktop() {
        for (said, printed) in [
            ("Ctrl+Alt+V", "Ctrl+Alt+V"),
            ("Press <Control><Alt>v", "Ctrl+Alt+V"),
            ("<Shift><Super>F5", "Shift+Super+F5"),
            ("", ""),
        ] {
            assert_eq!(as_printed(said.to_owned()), printed);
        }
    }

    #[test]
    fn a_key_that_is_held_is_pressed_once() {
        let mut held = HashMap::new();
        let start = Instant::now();
        let at = |milliseconds| start + Duration::from_millis(milliseconds);
        assert!(is_new_press(&mut held, "view", at(0)));
        for repeat in [600, 640, 680, 1500] {
            assert!(!is_new_press(&mut held, "view", at(repeat)));
        }
        assert!(is_new_press(&mut held, "start", at(1600)));
        held.remove("view");
        assert!(is_new_press(&mut held, "view", at(1700)));
        assert!(is_new_press(&mut held, "view", at(3000)));
    }
}
