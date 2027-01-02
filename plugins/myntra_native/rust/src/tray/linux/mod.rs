//! A status notifier item and its menu on the session bus. Whatever shows them asks
//! for them there; nothing is drawn here.

mod icon;
mod item;
mod line;
mod menu;

use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use tokio::sync::watch;
use tokio::task::JoinHandle;
use zbus::Connection;

use super::engine::Desk;
use super::rules::{Change, Look, Row};
use super::system::{Hitch, System};
use crate::api::common::Failure;
use crate::base::{FailureKind, background};

use icon::Icon;
pub use item::take_activation_token;

struct Stall {
    desk: Arc<Desk>,
    exhibit: Mutex<Exhibit>,
    line: watch::Sender<Line>,
}

#[derive(Default)]
struct Exhibit {
    look: Option<Look<Arc<Icon>>>,
    /// Goes up with every change of the menu.
    revision: u32,
}

#[derive(Clone)]
enum Line {
    /// Not long after the start, so it pays to wait for it.
    Opening,
    Down,
    Open {
        connection: Connection,
        /// Who takes items now, by the name that is never given twice.
        watcher: Option<String>,
    },
}

impl Stall {
    fn exhibit(&self) -> MutexGuard<'_, Exhibit> {
        self.exhibit.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// What was there before.
    fn put(&self, look: Look<Arc<Icon>>) -> Arc<Vec<Row>> {
        let mut exhibit = self.exhibit();
        let rows = look.rows.clone();
        let before = exhibit.look.replace(look).map(|look| look.rows);
        let before = before.unwrap_or_default();
        if before != rows {
            exhibit.revision += 1;
        }
        before
    }
}

pub struct Real {
    stall: Arc<Stall>,
    line: watch::Receiver<Line>,
    keeper: JoinHandle<()>,
}

impl Real {
    pub fn new(desk: Arc<Desk>) -> Self {
        let stall = Arc::new(Stall {
            desk,
            exhibit: Mutex::default(),
            line: watch::Sender::new(Line::Opening),
        });
        Self {
            line: stall.line.subscribe(),
            keeper: background::spawn(line::keep(stall.clone())),
            stall,
        }
    }
}

impl System for Real {
    type Icon = Arc<Icon>;
    const SHOWS_SPEED: bool = false;

    async fn load(file: &str) -> Result<Arc<Icon>, Failure> {
        let file = file.to_owned();
        background::blocking(move || Icon::read(&file).map(Arc::new)).await
    }

    async fn show(&mut self, look: &Look<Arc<Icon>>, change: Change) -> Result<(), Hitch> {
        let before = self.stall.put(look.clone());
        let not_ready = |code| Hitch::Told(Failure::new(FailureKind::NotReady, code));
        let line = self
            .line
            .wait_for(|line| !matches!(line, Line::Opening))
            .await
            .map_err(|_| not_ready("tray.no-bus"))?
            .clone();
        let Line::Open {
            connection,
            watcher,
        } = line
        else {
            return Err(not_ready("tray.no-bus"));
        };
        if watcher.is_none() {
            return Err(not_ready("tray.no-watcher"));
        }
        let done = if change.everything {
            line::register(&connection).await
        } else {
            announce(&connection, &self.stall, change, &before).await
        };
        done.map_err(|error| {
            let failure = Failure::new(FailureKind::Other, "tray.bus");
            Hitch::Later(failure.with_detail(error))
        })
    }

    async fn remove(&mut self) -> bool {
        self.keeper.abort();
        if let Line::Open { connection, .. } = self.stall.line.send_replace(Line::Down) {
            // Whoever shows the item sees that its owner is gone.
            return connection.close().await.is_ok();
        }
        true
    }
}

async fn announce(
    connection: &Connection,
    stall: &Stall,
    change: Change,
    before: &[Row],
) -> zbus::Result<()> {
    if change.icon {
        item::announce(connection, "NewIcon").await?;
    }
    if change.label {
        item::announce(connection, "NewToolTip").await?;
    }
    if change.rows {
        menu::announce(connection, stall, before).await?;
    }
    Ok(())
}
