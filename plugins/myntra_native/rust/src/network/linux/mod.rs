//! The kernel says that something has moved, and where traffic goes.

mod kernel;
mod servers;
mod waking;

use tokio::task::JoinHandle;

pub use waking::hear_waking;

use super::scene::Scene;
use super::watch::{Bell, System};
use crate::base::{Failure, background};

pub struct Here;

pub fn here() -> Here {
    Here
}

pub struct Ears(Vec<JoinHandle<()>>);

impl Drop for Ears {
    fn drop(&mut self) {
        for task in &self.0 {
            task.abort();
        }
    }
}

impl System for Here {
    type Ears = Ears;

    async fn listen(&self, bell: &Bell) -> Result<Ears, Failure> {
        let news = kernel::News::open()?;
        let ring = bell.clone();
        let mut ears = Ears(vec![background::spawn(async move {
            loop {
                if let Err(error) = news.heard().await {
                    return ring.deaf(Failure::from_io("network.kernel", &error));
                }
                ring.ring();
            }
        })]);
        let ring = bell.clone();
        match servers::News::open() {
            Ok(mut news) => ears.0.push(background::spawn(async move {
                loop {
                    if let Err(error) = news.heard().await {
                        return ring.deaf(Failure::from_io("network.servers", &error));
                    }
                    ring.ring();
                }
            })),
            // The servers are still compared each time that something else moves.
            Err(error) => log::warn!("the servers for names are not watched: {error}"),
        }
        Ok(ears)
    }

    async fn look(&self) -> Result<Scene, Failure> {
        background::blocking(|| {
            // Our own servers are set after our card is there.
            let servers = servers::read();
            let (cards, routes) =
                kernel::look().map_err(|error| Failure::from_io("network.look", &error))?;
            Ok(Scene {
                cards,
                routes,
                servers,
            })
        })
        .await
    }
}
