//! The store of the system says that something has moved, and the kernel where traffic
//! goes. `NWPathMonitor` says the same network again every few minutes, so it is no use.

mod routes;
mod store;

use std::collections::BTreeMap;
use std::net::IpAddr;
use std::ptr::NonNull;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use block2::RcBlock;
use objc2_app_kit::{NSWorkspace, NSWorkspaceDidWakeNotification};
use objc2_foundation::NSNotification;

use super::scene::{Card, Scene};
use super::watch::{Bell, System};
use crate::base::main_thread::{self, When};
use crate::base::{Failure, background};

/// How often the link of each card has gone up or down. When it is back before anybody
/// looks, this is all that is left of it.
#[derive(Clone, Default)]
struct Links(Arc<Mutex<BTreeMap<String, u32>>>);

impl Links {
    fn moved(&self, card: &str) {
        *self.lock().entry(card.to_owned()).or_default() += 1;
    }

    fn of(&self, card: &str) -> u32 {
        self.lock().get(card).copied().unwrap_or_default()
    }

    fn lock(&self) -> MutexGuard<'_, BTreeMap<String, u32>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub struct Here {
    links: Links,
}

pub fn here() -> Here {
    Here {
        links: Links::default(),
    }
}

impl System for Here {
    type Ears = store::Ears;

    async fn listen(&self, bell: &Bell) -> Result<store::Ears, Failure> {
        store::Ears::open(bell.clone(), self.links.clone())
    }

    async fn look(&self) -> Result<Scene, Failure> {
        let links = self.links.clone();
        background::blocking(move || {
            // The settings name our own servers a moment longer than our card is there.
            let mut scene = store::read(&links)?;
            complete(&mut scene.cards, routes::prefixes);
            scene.routes = routes::read()?;
            Ok(scene)
        })
        .await
    }
}

/// The network of a tunnel tells which servers for names are behind it.
fn complete(cards: &mut [Card], prefixes: impl FnOnce() -> Vec<(IpAddr, u8)>) {
    let mut addresses = cards
        .iter_mut()
        .filter(|card| card.is_tunnel)
        .flat_map(|card| &mut card.addresses)
        .filter(|address| address.ip.is_ipv4())
        .peekable();
    if addresses.peek().is_none() {
        return;
    }
    let prefixes = prefixes();
    for address in addresses {
        let known = prefixes.iter().find(|(ip, _)| *ip == address.ip);
        address.prefix = known.map_or(address.prefix, |(_, prefix)| *prefix);
    }
}

pub fn hear_waking(woke: fn()) {
    let observe = move || {
        let block = RcBlock::new(move |_: NonNull<NSNotification>| woke());
        // SAFETY: the name is a constant of AppKit, nil means any sender, and the block
        // may run on any thread.
        let observer = unsafe {
            NSWorkspace::sharedWorkspace()
                .notificationCenter()
                .addObserverForName_object_queue_usingBlock(
                    Some(NSWorkspaceDidWakeNotification),
                    None,
                    None,
                    &block,
                )
        };
        // The center lets go of the block along with this.
        std::mem::forget(observer);
    };
    if let Err(failure) = main_thread::post(When::Settled, observe) {
        log::warn!("nobody will say that the computer woke up: {failure}");
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::network::scene::Address;

    #[test]
    fn a_tunnel_gets_its_prefix_and_other_cards_keep_theirs() {
        let ip = IpAddr::from([10, 117, 0, 1]);
        let card = |is_tunnel| Card {
            is_tunnel,
            addresses: vec![Address { ip, prefix: 32 }],
            ..Card::default()
        };
        let mut cards = [card(true), card(false)];
        complete(&mut cards, || vec![(ip, 30)]);
        assert_eq!(cards.map(|card| card.addresses[0].prefix), [30, 32]);
        complete(&mut [card(false)], || panic!("nobody needs them"));
    }
}
