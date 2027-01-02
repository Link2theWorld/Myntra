//! The connection to the session bus, and who is there to show a tray. Nothing is
//! looked up by the clock: the bus tells of every change.

use std::num::NonZeroUsize;
use std::sync::Arc;
use std::time::Duration;

use futures_util::StreamExt;
use tokio::sync::Notify;
use zbus::message::Type;
use zbus::{Connection, MessageStream};

use super::super::rules::Backoff;
use super::{Line, Stall, item};
use crate::api::tray::TrayPlace;

const BUS: &str = "org.freedesktop.DBus";
const WATCHER: &str = "org.kde.StatusNotifierWatcher";
const WATCHER_PATH: &str = "/StatusNotifierWatcher";
/// What does not answer by then is as good as not there.
const PATIENCE: Duration = Duration::from_secs(2);
const ROOM: NonZeroUsize = NonZeroUsize::new(256).expect("not zero");

pub async fn keep(stall: Arc<Stall>) {
    let mut backoff = Backoff::default();
    loop {
        match open().await {
            Ok(messages) => {
                backoff.reset();
                serve(&stall, messages).await;
                log::warn!("the session bus is gone");
            }
            Err(error) => log::warn!("no session bus: {error}"),
        }
        stall.line.send_replace(Line::Down);
        stall.desk.place(TrayPlace::Unknown);
        stall.desk.lost();
        tokio::time::sleep(backoff.next()).await;
    }
}

async fn open() -> zbus::Result<MessageStream> {
    let messages = zbus::connection::Builder::session()
        .method_timeout(PATIENCE)
        .max_queued(ROOM)
        .build_message_stream()
        .await?;
    let connection = Connection::from(&messages);
    let rules = [
        format!("sender='{BUS}',interface='{BUS}',member='NameOwnerChanged',arg0='{WATCHER}'"),
        format!("interface='{WATCHER}',member='StatusNotifierHostRegistered'"),
        format!("interface='{WATCHER}',member='StatusNotifierHostUnregistered'"),
    ];
    for rule in rules {
        let rule = format!("type='signal',{rule}");
        ask_bus(&connection, "AddMatch", &rule).await?;
    }
    Ok(messages)
}

async fn ask_bus(connection: &Connection, what: &str, about: &str) -> zbus::Result<zbus::Message> {
    connection
        .call_method(Some(BUS), "/org/freedesktop/DBus", Some(BUS), what, &about)
        .await
}

/// Until the connection ends.
async fn serve(stall: &Arc<Stall>, mut messages: MessageStream) {
    let connection = Connection::from(&messages);
    let changed = Notify::new();
    changed.notify_one();
    let answering = async {
        while let Some(Ok(message)) = messages.next().await {
            match message.message_type() {
                Type::MethodCall => item::answer(stall, &connection, &message).await,
                Type::Signal => {
                    let header = message.header();
                    let member = header.member().map(|member| member.as_str());
                    if member != Some("NameAcquired") {
                        changed.notify_one();
                    }
                }
                _ => {}
            }
        }
    };
    // Side by side: whoever we ask something may have a question first.
    tokio::select! {
        () = answering => {}
        () = watch(stall, &connection, &changed) => {}
    }
}

async fn watch(stall: &Stall, connection: &Connection, changed: &Notify) {
    loop {
        changed.notified().await;
        let watcher = owner(connection).await;
        let place = match &watcher {
            Some(_) => place(connection).await,
            None => TrayPlace::Absent,
        };
        let now = Line::Open {
            connection: connection.clone(),
            watcher: watcher.clone(),
        };
        let has_another = match stall.line.send_replace(now) {
            // Whoever shows the first picture has been waiting for this.
            Line::Opening => false,
            Line::Down => true,
            Line::Open { watcher: last, .. } => last != watcher,
        };
        stall.desk.place(place);
        if has_another {
            stall.desk.lost();
        }
    }
}

async fn owner(connection: &Connection) -> Option<String> {
    let owner = ask_bus(connection, "GetNameOwner", WATCHER).await.ok()?;
    owner.body().deserialize().ok()
}

async fn place(connection: &Connection) -> TrayPlace {
    let answer = connection
        .call_method(
            Some(WATCHER),
            WATCHER_PATH,
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(WATCHER, "IsStatusNotifierHostRegistered"),
        )
        .await;
    let is_shown = answer.and_then(|answer| {
        let value: zbus::OwnedVariant = answer.body().deserialize()?;
        bool::try_from(value)
    });
    match is_shown {
        Ok(true) => TrayPlace::Present,
        Ok(false) => TrayPlace::Absent,
        Err(error) => {
            log::warn!("nobody says whether a tray is shown: {error}");
            TrayPlace::Unknown
        }
    }
}

/// Doing it again does no harm.
pub async fn register(connection: &Connection) -> zbus::Result<()> {
    let name = format!("org.kde.StatusNotifierItem-{}-1", std::process::id());
    connection.request_name(name.as_str()).await?;
    connection
        .call_method(
            Some(WATCHER),
            WATCHER_PATH,
            Some(WATCHER),
            "RegisterStatusNotifierItem",
            &name,
        )
        .await?;
    Ok(())
}
