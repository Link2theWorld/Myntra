//! The icon in the notification area. Explorer can take seconds to answer, so the
//! icon has a thread that nobody waits for.

mod dark;
mod icon;
mod menu;
mod thread;

use std::sync::Arc;

use super::engine::Desk;
use super::rules::{Change, Look};
use super::system::{Hitch, System};
use crate::api::common::Failure;
use crate::base::background;

use icon::Icon;
use thread::Thread;

pub struct Real {
    desk: Arc<Desk>,
    thread: Option<Thread>,
}

impl Real {
    pub fn new(desk: Arc<Desk>) -> Self {
        Self { desk, thread: None }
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
        // The menu is read when it opens.
        if !(change.everything || change.icon || change.label) {
            return Ok(());
        }
        let thread = match &self.thread {
            Some(thread) => thread,
            None => {
                let started = Thread::start(self.desk.clone()).await;
                self.thread.insert(started.map_err(Hitch::Later)?)
            }
        };
        let (icon, label) = (look.icon.clone(), look.label.clone());
        thread
            .call(move |tray| tray.show(icon, &label))
            .await
            .map_err(Hitch::Later)
    }

    async fn remove(&mut self) -> bool {
        match self.thread.take() {
            Some(thread) => thread.call(|tray| Ok(tray.remove())).await == Ok(true),
            None => true,
        }
    }
}
