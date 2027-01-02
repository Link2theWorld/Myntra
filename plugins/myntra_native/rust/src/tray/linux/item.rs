//! `org.kde.StatusNotifierItem`, and how any call from the bus finds its answer.

use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};

use zbus::message::Header;
use zbus::{Connection, Message, ObjectPath, Variant};

use super::{Stall, menu};
use crate::base::edition;

pub const PATH: &str = "/StatusNotifierItem";
const INTERFACE: &str = "org.kde.StatusNotifierItem";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";
const PEER: &str = "org.freedesktop.DBus.Peer";

type Properties = HashMap<&'static str, Variant<'static>>;

/// What a desktop on Wayland gives with a click, so that the window may come to the
/// front for it. Each is good for once.
static ACTIVATION: Mutex<Option<String>> = Mutex::new(None);

pub fn take_activation_token() -> Option<String> {
    ACTIVATION
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .take()
}

pub async fn announce(connection: &Connection, signal: &str) -> zbus::Result<()> {
    connection
        .emit_signal(None::<&str>, PATH, INTERFACE, signal, &())
        .await
}

pub async fn answer(stall: &Stall, connection: &Connection, call: &Message) {
    let header = call.header();
    if let Err(error) = answer_or_fail(stall, connection, call, &header).await {
        log::debug!("a call to the tray had no answer: {error}");
        let name = "org.freedesktop.DBus.Error.InvalidArgs";
        let _ = connection
            .reply_error(&header, name, &(error.to_string(),))
            .await;
    }
}

async fn answer_or_fail(
    stall: &Stall,
    connection: &Connection,
    call: &Message,
    header: &Header<'_>,
) -> zbus::Result<()> {
    let text = |part: Option<&str>| part.unwrap_or_default().to_owned();
    let path = text(header.path().map(|path| path.as_str()));
    let interface = text(header.interface().map(|interface| interface.as_str()));
    let member = text(header.member().map(|member| member.as_str()));
    let body = call.body();
    match (path.as_str(), interface.as_str(), member.as_str()) {
        (PATH | menu::PATH, PROPERTIES, "Get") => {
            let (of, name): (String, String) = body.deserialize()?;
            match properties(stall, &path, &of).remove(name.as_str()) {
                Some(value) => connection.reply(header, &value).await,
                None => unknown(connection, header, "UnknownProperty", &name).await,
            }
        }
        (PATH | menu::PATH, PROPERTIES, "GetAll") => {
            let of: String = body.deserialize()?;
            connection
                .reply(header, &properties(stall, &path, &of))
                .await
        }
        (_, PEER, "Ping") => connection.reply(header, &()).await,
        // The left button, and the middle one.
        (PATH, _, "Activate" | "SecondaryActivate") => {
            stall.desk.click();
            connection.reply(header, &()).await
        }
        (PATH, _, "ProvideXdgActivationToken") => {
            let token: String = body.deserialize()?;
            *ACTIVATION.lock().unwrap_or_else(PoisonError::into_inner) = Some(token);
            connection.reply(header, &()).await
        }
        // The desktop opens the menu by itself.
        (PATH, _, "ContextMenu" | "Scroll") => connection.reply(header, &()).await,
        (menu::PATH, _, _) if menu::knows(&member) => {
            menu::answer(stall, connection, &body, header, &member).await
        }
        _ => unknown(connection, header, "UnknownMethod", &member).await,
    }
}

async fn unknown(
    connection: &Connection,
    header: &Header<'_>,
    what: &str,
    name: &str,
) -> zbus::Result<()> {
    let error = format!("org.freedesktop.DBus.Error.{what}");
    connection.reply_error(header, error, &(name,)).await
}

fn properties(stall: &Stall, path: &str, of: &str) -> Properties {
    match (path, of) {
        (PATH, INTERFACE) => of_item(stall),
        (menu::PATH, menu::INTERFACE) => menu::properties(),
        _ => Properties::new(),
    }
}

fn of_item(stall: &Stall) -> Properties {
    let exhibit = stall.exhibit();
    let Some(look) = &exhibit.look else {
        return Properties::new();
    };
    let (id, title) = edition::chosen().map_or(("myntra", "Myntra"), |edition| {
        (edition.linux_tray, edition.display_name)
    });
    let icon = &look.icon;
    let picture = vec![(icon.width, icon.height, icon.points.clone())];
    let none = Vec::<(i32, i32, Vec<u8>)>::new;
    let tip = (String::new(), none(), look.label.clone(), String::new());
    Properties::from([
        ("Category", "ApplicationStatus".into()),
        ("Id", id.into()),
        ("Title", title.into()),
        ("Status", "Active".into()),
        ("WindowId", 0i32.into()),
        ("IconThemePath", "".into()),
        ("IconName", icon.file.clone().into()),
        ("IconPixmap", picture.into()),
        ("OverlayIconName", "".into()),
        ("OverlayIconPixmap", none().into()),
        ("AttentionIconName", "".into()),
        ("AttentionIconPixmap", none().into()),
        ("AttentionMovieName", "".into()),
        ("ToolTip", tip.into()),
        ("ItemIsMenu", false.into()),
        (
            "Menu",
            ObjectPath::from_static_str_unchecked(menu::PATH).into(),
        ),
    ])
}
