//! What a system says about its network at one moment, and what of it matters: the way
//! out, the servers for names, and whether another VPN has the traffic. Cards that do
//! not lead out, the strength of a signal and the age of an address are not in here,
//! so they cannot be taken for another network.

use std::collections::BTreeSet;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

/// A VPN that wants everything often splits the internet into a few wide routes, to be
/// preferred to the default one. Each of the ways to split it covers these two.
const SOMEWHERE: (Ipv4Addr, Ipv6Addr) = (
    Ipv4Addr::new(65, 0, 0, 1),
    Ipv6Addr::new(0x2400, 0, 0, 0, 0, 0, 0, 1),
);
/// More than this is the network of somebody, and not the internet.
const NARROWEST: u8 = 8;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Scene {
    pub cards: Vec<Card>,
    pub routes: Vec<Route>,
    pub servers: Vec<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Card {
    pub name: String,
    /// Another one after the card was taken out and put in again.
    pub id: u64,
    pub is_usable: bool,
    pub is_tunnel: bool,
    /// How often it was connected or cut off, where that can happen between two looks.
    pub link_changes: u32,
    pub addresses: Vec<Address>,
    /// For names, where the system has them for each card.
    pub servers: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Address {
    pub ip: IpAddr,
    pub prefix: u8,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Route {
    pub is_ipv6: bool,
    pub prefix: u8,
    pub card: String,
    pub gateway: Option<String>,
    pub metric: u32,
    /// The table that everything looks at, not one that a VPN has for itself.
    pub is_main: bool,
}

/// Whether a route takes the internet, or a good part of it. The others do not belong
/// into a [`Scene`].
pub fn is_wide(destination: IpAddr, prefix: u8) -> bool {
    let somewhere = match destination {
        IpAddr::V4(_) => SOMEWHERE.0.into(),
        IpAddr::V6(_) => SOMEWHERE.1.into(),
    };
    prefix <= NARROWEST && Network::of(destination, prefix) == Network::of(somewhere, prefix)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Network {
    is_ipv6: bool,
    prefix: u8,
    bits: u128,
}

impl Network {
    fn of(ip: IpAddr, prefix: u8) -> Self {
        let (bits, length) = match ip {
            IpAddr::V4(ip) => (u128::from(ip.to_bits()), 32),
            IpAddr::V6(ip) => (ip.to_bits(), 128),
        };
        let rest = length - u32::from(prefix).min(length);
        Self {
            is_ipv6: ip.is_ipv6(),
            prefix,
            bits: bits.checked_shr(rest).unwrap_or_default(),
        }
    }

    fn has(&self, ip: IpAddr) -> bool {
        *self == Self::of(ip, self.prefix)
    }
}

/// The card of our own VPN, which is not there as far as the others are concerned.
#[derive(Clone, Debug, Default)]
pub struct Own {
    name: Option<String>,
    /// Former names, for as long as the system takes to clean up after them.
    leaving: BTreeSet<String>,
    /// The servers for names that lie in one of them are our own. They stay in the
    /// settings a moment longer than the card.
    networks: BTreeSet<Network>,
}

impl Own {
    pub fn rename(&mut self, name: Option<String>) {
        self.leaving.extend(self.name.take());
        if let Some(name) = &name {
            self.leaving.remove(name);
        }
        self.name = name;
    }

    fn is(&self, card: &str) -> bool {
        self.name.as_deref() == Some(card) || self.leaving.contains(card)
    }

    pub fn learn(&mut self, scene: &Scene) {
        self.leaving
            .retain(|name| scene.cards.iter().any(|card| card.name == *name));
        let networks: Vec<Network> = scene
            .cards
            .iter()
            .filter(|card| self.is(&card.name))
            .flat_map(|card| &card.addresses)
            .filter(|address| is_told_apart(address.ip))
            .map(|address| Network::of(address.ip, address.prefix))
            .collect();
        self.networks.extend(networks);
    }

    fn has_server(&self, server: IpAddr) -> bool {
        self.networks.iter().any(|network| network.has(server))
    }
}

/// The same address may be on every card.
fn is_told_apart(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => !ip.is_link_local(),
        IpAddr::V6(ip) => !ip.is_unicast_link_local(),
    }
}

/// Two of these are compared to tell whether the network has changed.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Photo {
    pub ipv4: Option<WayOut>,
    pub ipv6: Option<WayOut>,
    /// None when only our own can be seen. Those of the network are behind them.
    pub servers: Option<BTreeSet<String>>,
    pub vpns: BTreeSet<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WayOut {
    pub card: String,
    pub id: u64,
    pub gateway: Option<String>,
    pub addresses: BTreeSet<Address>,
    pub link_changes: u32,
}

impl Photo {
    pub fn is_online(&self) -> bool {
        self.ipv4.is_some() || self.ipv6.is_some()
    }

    pub fn of(scene: &Scene, own: &Own) -> Self {
        let usable: Vec<&Card> = scene
            .cards
            .iter()
            .filter(|card| card.is_usable && !own.is(&card.name))
            .collect();
        let ways = [false, true].map(|is_ipv6| way_out(scene, &usable, is_ipv6));
        let of_cards = usable
            .iter()
            .filter(|card| ways.iter().flatten().any(|way| way.card == card.name))
            .flat_map(|card| &card.servers);
        let servers = servers(scene.servers.iter().chain(of_cards), own);
        let vpns = [false, true]
            .iter()
            .flat_map(|&is_ipv6| vpns(scene, &usable, is_ipv6))
            .collect();
        let [ipv4, ipv6] = ways;
        Self {
            ipv4,
            ipv6,
            servers,
            vpns,
        }
    }
}

fn way_out(scene: &Scene, usable: &[&Card], is_ipv6: bool) -> Option<WayOut> {
    let (route, card) = scene
        .routes
        .iter()
        .filter(|route| route.is_ipv6 == is_ipv6 && route.prefix == 0 && route.is_main)
        .filter_map(|route| Some((route, card_of(route, usable)?)))
        .min_by_key(|(route, _)| route.metric)?;
    let addresses: BTreeSet<Address> = card
        .addresses
        .iter()
        .copied()
        .filter(|address| address.ip.is_ipv6() == is_ipv6 && is_told_apart(address.ip))
        .collect();
    // A router announces itself for IPv6 even when it has no addresses to give.
    if is_ipv6 && addresses.is_empty() {
        return None;
    }
    Some(WayOut {
        card: card.name.clone(),
        id: card.id,
        gateway: route.gateway.clone(),
        addresses,
        link_changes: card.link_changes,
    })
}

/// The tunnel that the main table prefers, and each that has a table for itself.
fn vpns<'a>(
    scene: &'a Scene,
    usable: &'a [&'a Card],
    is_ipv6: bool,
) -> impl Iterator<Item = String> + 'a {
    let routes = || {
        scene
            .routes
            .iter()
            .filter(move |route| route.is_ipv6 == is_ipv6)
            .filter_map(|route| Some((route, card_of(route, usable)?)))
    };
    let preferred = routes()
        .filter(|(route, _)| route.is_main)
        .min_by_key(|(route, _)| (u8::MAX - route.prefix, route.metric));
    let apart = routes().filter(|(route, _)| !route.is_main);
    preferred
        .into_iter()
        .chain(apart)
        .filter(|(_, card)| card.is_tunnel)
        .map(|(_, card)| card.name.clone())
}

fn card_of<'a>(route: &Route, cards: &[&'a Card]) -> Option<&'a Card> {
    cards.iter().copied().find(|card| card.name == route.card)
}

fn servers<'a>(listed: impl Iterator<Item = &'a String>, own: &Own) -> Option<BTreeSet<String>> {
    let mut is_hidden = false;
    let mut servers = BTreeSet::new();
    for server in listed {
        let ip = server.split('%').next().unwrap_or_default().parse();
        if ip.is_ok_and(|ip: IpAddr| ip.is_loopback() || own.has_server(ip)) {
            is_hidden = true;
        } else {
            servers.insert(server.clone());
        }
    }
    (!is_hidden || !servers.is_empty()).then_some(servers)
}
