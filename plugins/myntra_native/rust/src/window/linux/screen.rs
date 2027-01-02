//! Whether anybody can see the screen. Some desktops tell the login service that it is
//! locked and some only say that their screen saver is on, so both are heard.

use std::fmt::Display;
use std::time::Duration;

use futures_util::StreamExt;
use futures_util::stream::select;
use serde::de::DeserializeOwned;
use zbus::{Connection, DynamicType, Message, MessageStream, OwnedObjectPath, OwnedVariant};

use crate::base::{Failure, FailureKind, background, bus};
use crate::window::rules::Dark;

const BUS: &str = "org.freedesktop.DBus";
const BUS_PATH: &str = "/org/freedesktop/DBus";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const LOGIN: &str = "org.freedesktop.login1";

/// The name is that of the service and of its interface.
struct Saver {
    name: &'static str,
    path: &'static str,
    cause: Dark,
}

const SAVERS: [Saver; 2] = [
    Saver {
        name: "org.gnome.ScreenSaver",
        path: "/org/gnome/ScreenSaver",
        cause: Dark::Saver,
    },
    Saver {
        name: "org.freedesktop.ScreenSaver",
        path: "/ScreenSaver",
        cause: Dark::OldSaver,
    },
];

/// Seconds to wait before listening again after the connection broke.
const AGAIN: [u64; 5] = [1, 2, 4, 15, 60];

pub fn watch() {
    background::spawn(keep(Dark::Locked, follow_session));
    for saver in &SAVERS {
        background::spawn(keep(saver.cause, || follow_saver(saver)));
    }
}

/// Nobody left to ask means that the window can be seen: better to draw in vain than to
/// stand still in front of somebody.
async fn keep(cause: Dark, follow: impl AsyncFn() -> Result<(), Failure>) {
    for seconds in AGAIN {
        let heard = follow().await;
        report(cause, false);
        if let Err(failure) = heard {
            log::info!("nobody says when the screen is off ({cause:?}): {failure}");
            return;
        }
        tokio::time::sleep(Duration::from_secs(seconds)).await;
    }
}

fn report(cause: Dark, is_so: bool) {
    crate::window::tell(move |window| window.darken(cause, is_so));
}

fn lost(error: impl Display) -> Failure {
    Failure::new(FailureKind::NotReady, "window.screen").with_detail(error)
}

/// Comes back once the connection is gone. Myntra may run outside of the session it is
/// seen in, so that is found by its user and not by this process.
async fn follow_session() -> Result<(), Failure> {
    let connection = bus::system().await?;
    // SAFETY: has no preconditions.
    let user = unsafe { libc::getuid() };
    let user: OwnedObjectPath = Service {
        connection: &connection,
        name: LOGIN,
        path: "/org/freedesktop/login1",
    }
    .call("org.freedesktop.login1.Manager", "GetUser", &(user,))
    .await?;
    let (name, session): (String, OwnedObjectPath) = Service {
        connection: &connection,
        name: LOGIN,
        path: user.as_str(),
    }
    .get("org.freedesktop.login1.User", "Display")
    .await?;
    if name.is_empty() {
        return Err(lost("nobody is logged in to a screen"));
    }

    let session = Service {
        connection: &connection,
        name: LOGIN,
        path: session.as_str(),
    };
    let mut changes = session.signals(PROPERTIES, "PropertiesChanged", "").await?;
    loop {
        let hint = session.get("org.freedesktop.login1.Session", "LockedHint");
        report(Dark::Locked, hint.await.unwrap_or_default());
        if changes.next().await.is_none() {
            return Ok(());
        }
    }
}

async fn follow_saver(saver: &Saver) -> Result<(), Failure> {
    let connection = bus::session().await?;
    let connection = &connection;
    let (name, path) = (saver.name, saver.path);
    let service = Service {
        connection,
        name,
        path,
    };
    let bus = Service {
        connection,
        name: BUS,
        path: BUS_PATH,
    };
    let about_it = format!(",arg0='{name}'");
    let owners = bus.signals(BUS, "NameOwnerChanged", &about_it).await?;
    let changes = service.signals(name, "ActiveChanged", "").await?;
    let mut news = select(owners, changes);
    loop {
        // A question to a service that is not running would start it.
        let is_there = bus.call(BUS, "NameHasOwner", &(name,)).await?;
        let is_on = is_there
            && service
                .call(name, "GetActive", &())
                .await
                .unwrap_or_default();
        report(saver.cause, is_on);
        if news.next().await.is_none() {
            return Ok(());
        }
    }
}

/// One object of a program on the bus.
struct Service<'a> {
    connection: &'a Connection,
    name: &'static str,
    path: &'a str,
}

impl Service<'_> {
    async fn ask(
        &self,
        interface: &str,
        method: &str,
        arguments: &(impl serde::Serialize + DynamicType),
    ) -> Result<Message, Failure> {
        let destination = Some(self.name);
        self.connection
            .call_method(destination, self.path, Some(interface), method, arguments)
            .await
            .map_err(lost)
    }

    async fn call<T: DeserializeOwned + zbus::zvariant::Type>(
        &self,
        interface: &str,
        method: &str,
        arguments: &(impl serde::Serialize + DynamicType),
    ) -> Result<T, Failure> {
        let answer = self.ask(interface, method, arguments).await?;
        answer.body().deserialize().map_err(lost)
    }

    async fn get<T>(&self, interface: &str, property: &str) -> Result<T, Failure>
    where
        T: TryFrom<OwnedVariant, Error: Display>,
    {
        let arguments = (interface, property);
        let value: OwnedVariant = self.call(PROPERTIES, "Get", &arguments).await?;
        T::try_from(value).map_err(lost)
    }

    async fn signals(
        &self,
        interface: &str,
        member: &str,
        more: &str,
    ) -> Result<MessageStream, Failure> {
        let (name, path) = (self.name, self.path);
        let rule = format!(
            "type='signal',sender='{name}',path='{path}',interface='{interface}',\
             member='{member}'{more}"
        );
        MessageStream::for_match_rule(rule.as_str(), self.connection, None)
            .await
            .map_err(lost)
    }
}
