use std::ffi::c_void;
use std::net::IpAddr;
use std::ptr::NonNull;
use std::sync::Arc;
use std::time::Duration;

use dispatch2::{DispatchQueue, DispatchRetained, DispatchTime};
use objc2_core_foundation::{
    CFArray, CFBoolean, CFDictionary, CFNumber, CFRetained, CFString, CFType,
};
use objc2_system_configuration::{SCDynamicStore, SCDynamicStoreContext};

use super::Links;
use crate::base::{Failure, FailureKind};
use crate::network::scene::{Address, Card, Scene};
use crate::network::watch::Bell;

const NAME: &str = "myntra-network";
const SERVERS: &str = "State:/Network/Global/DNS";
const GLOBAL: [&str; 3] = [
    "State:/Network/Global/IPv4",
    "State:/Network/Global/IPv6",
    SERVERS,
];
const CARDS: &str = "State:/Network/Interface/";
const OF_CARDS: &str = "State:/Network/Interface/[^/]+/(IPv4|IPv6|Link)";

/// A VPN brings its card first and then its routes, about which the store is silent.
const ROUTES_FOLLOW: [Duration; 3] = [
    Duration::from_millis(250),
    Duration::from_secs(1),
    Duration::from_secs(3),
];

const DUPLICATED: i64 = 0x04;
const TENTATIVE: i64 = 0x02;
const DETACHED: i64 = 0x08;
const DEPRECATED: i64 = 0x10;
const TEMPORARY: i64 = 0x80;

struct Listener {
    bell: Bell,
    links: Links,
    queue: DispatchRetained<DispatchQueue>,
}

pub struct Ears(CFRetained<SCDynamicStore>);

// SAFETY: a session may be used from any thread, and this only ends it.
unsafe impl Send for Ears {}

impl Ears {
    pub(super) fn open(bell: Bell, links: Links) -> Result<Self, Failure> {
        let queue = DispatchQueue::new(NAME, None);
        let listener = Arc::new(Listener {
            bell,
            links,
            queue: queue.clone(),
        });
        let mut context = SCDynamicStoreContext {
            version: 0,
            info: Arc::as_ptr(&listener).cast_mut().cast(),
            retain: Some(retain),
            release: Some(release),
            copyDescription: None,
        };
        // SAFETY: the context is copied, and the session holds on to the listener.
        let store = unsafe {
            SCDynamicStore::new(
                None,
                &CFString::from_static_str(NAME),
                Some(changed),
                &mut context,
            )
        }
        .ok_or_else(|| unreachable("network.store"))?;
        // SAFETY: both are lists of strings.
        let is_listening = unsafe {
            store.set_notification_keys(Some(&texts(&GLOBAL)), Some(&texts(&[OF_CARDS])))
                && store.set_dispatch_queue(Some(&queue))
        };
        if is_listening {
            Ok(Self(store))
        } else {
            Err(unreachable("network.store-silent"))
        }
    }
}

impl Drop for Ears {
    fn drop(&mut self) {
        // SAFETY: without a queue the session stops to call back.
        unsafe { self.0.set_dispatch_queue(None) };
    }
}

fn unreachable(code: &'static str) -> Failure {
    Failure::new(FailureKind::NotReady, code)
}

unsafe extern "C-unwind" fn retain(listener: NonNull<c_void>) -> NonNull<c_void> {
    // SAFETY: it came out of an `Arc` of the same type, which is still held.
    unsafe { Arc::increment_strong_count(listener.as_ptr().cast::<Listener>()) };
    listener
}

unsafe extern "C-unwind" fn release(listener: NonNull<c_void>) {
    // SAFETY: gives back what `retain` took.
    unsafe { Arc::decrement_strong_count(listener.as_ptr().cast::<Listener>()) };
}

unsafe extern "C-unwind" fn changed(
    _store: NonNull<SCDynamicStore>,
    keys: NonNull<CFArray>,
    listener: *mut c_void,
) {
    // SAFETY: the session holds on to the listener for as long as it calls back.
    let listener = unsafe { &*listener.cast::<Listener>() };
    // SAFETY: the system gives a list of strings, and it lives as long as this call.
    let keys = unsafe { keys.as_ref().cast_unchecked::<CFString>() };
    if keys.is_empty() {
        // The server of the store has started over.
        listener
            .bell
            .deaf(Failure::closed("network.store-restarted"));
        return;
    }
    for key in keys.iter().map(|key| key.to_string()) {
        match card_and_kind(&key) {
            Some((card, "Link")) => listener.links.moved(card),
            Some((card, _)) if is_tunnel(card) => look_again(listener),
            _ => {}
        }
    }
    listener.bell.ring();
}

fn look_again(listener: &Listener) {
    for delay in ROUTES_FOLLOW {
        let bell = listener.bell.clone();
        if let Ok(time) = DispatchTime::try_from(delay) {
            let _ = listener.queue.after(time, move || bell.ring());
        }
    }
}

fn card_and_kind(key: &str) -> Option<(&str, &str)> {
    key.strip_prefix(CARDS)?.split_once('/')
}

pub(super) fn is_tunnel(card: &str) -> bool {
    let kind = card.trim_end_matches(|digit: char| digit.is_ascii_digit());
    matches!(kind, "utun" | "ppp" | "ipsec" | "tun" | "tap")
}

fn texts(texts: &[&str]) -> CFRetained<CFArray> {
    let texts: Vec<_> = texts.iter().map(|text| CFString::from_str(text)).collect();
    let array = CFArray::from_retained_objects(&texts);
    // SAFETY: an array of strings is an array of objects.
    unsafe { CFRetained::cast_unchecked(array) }
}

pub(super) fn read(links: &Links) -> Result<Scene, Failure> {
    // SAFETY: both are lists of strings, and without a session the system takes one of
    // its own.
    let content = unsafe {
        SCDynamicStore::multiple(None, Some(&texts(&[SERVERS])), Some(&texts(&[OF_CARDS])))
    }
    .ok_or_else(|| unreachable("network.store"))?;
    // SAFETY: the keys of the store are strings, and its values property lists.
    let content = unsafe { content.cast_unchecked::<CFString, CFType>() };
    let (keys, values) = content.to_vecs();
    let entries = keys
        .iter()
        .zip(&values)
        .filter_map(|(key, value)| Some((key.to_string(), Entry::read(value)?)))
        .collect::<Vec<_>>();
    Ok(scene(&entries, links))
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
struct Entry {
    addresses: Vec<String>,
    masks: Vec<String>,
    lengths: Vec<i64>,
    flags: Vec<i64>,
    servers: Vec<String>,
    is_active: Option<bool>,
}

impl Entry {
    fn read(value: &CFType) -> Option<Self> {
        let dictionary = value.downcast_ref::<CFDictionary>()?;
        // SAFETY: the keys of a property list are strings.
        let dictionary = unsafe { dictionary.cast_unchecked::<CFString, CFType>() };
        let list = |key: &'static str| -> Vec<CFRetained<CFType>> {
            let Some(list) = dictionary.get(&CFString::from_static_str(key)) else {
                return Vec::new();
            };
            list.downcast_ref::<CFArray>()
                // SAFETY: a list in a property list holds property lists.
                .map(|list| unsafe { list.cast_unchecked::<CFType>() }.to_vec())
                .unwrap_or_default()
        };
        let strings = |key| -> Vec<String> {
            let strings = list(key);
            let strings = strings.iter().filter_map(|item| item.downcast_ref());
            strings.map(|text: &CFString| text.to_string()).collect()
        };
        let numbers = |key| -> Vec<i64> {
            let numbers = list(key);
            let numbers = numbers.iter().filter_map(|item| item.downcast_ref());
            numbers
                .map(|number: &CFNumber| number.as_i64().unwrap_or_default())
                .collect()
        };
        Some(Self {
            addresses: strings("Addresses"),
            masks: strings("SubnetMasks"),
            lengths: numbers("PrefixLength"),
            flags: numbers("Flags"),
            servers: strings("ServerAddresses"),
            is_active: dictionary
                .get(&CFString::from_static_str("Active"))
                .and_then(|active| Some(active.downcast_ref::<CFBoolean>()?.as_bool())),
        })
    }

    /// Without those that the computer makes up for a day and drops again, and those
    /// that cannot be used yet or any more.
    fn addresses(&self) -> impl Iterator<Item = Address> + '_ {
        const LEFT_OUT: i64 = DUPLICATED | TENTATIVE | DETACHED | DEPRECATED | TEMPORARY;
        self.addresses
            .iter()
            .enumerate()
            .filter(|(at, _)| {
                self.flags
                    .get(*at)
                    .is_none_or(|flags| flags & LEFT_OUT == 0)
            })
            .filter_map(|(at, address)| {
                let ip: IpAddr = address.split('%').next()?.parse().ok()?;
                let prefix = match ip {
                    IpAddr::V4(_) => self
                        .masks
                        .get(at)
                        .and_then(|mask| mask.parse().ok())
                        .map_or(32, |mask: std::net::Ipv4Addr| mask.to_bits().leading_ones()),
                    IpAddr::V6(_) => self
                        .lengths
                        .get(at)
                        .and_then(|&length| u32::try_from(length).ok())
                        .unwrap_or(128),
                };
                Some(Address {
                    ip,
                    prefix: u8::try_from(prefix).ok()?,
                })
            })
    }
}

fn scene(entries: &[(String, Entry)], links: &Links) -> Scene {
    let mut scene = Scene::default();
    for (key, entry) in entries {
        if key == SERVERS {
            scene.servers.clone_from(&entry.servers);
            continue;
        }
        let Some((name, kind)) = card_and_kind(key) else {
            continue;
        };
        let at = scene.cards.iter().position(|card| card.name == name);
        let at = at.unwrap_or_else(|| {
            scene.cards.push(Card {
                name: name.to_owned(),
                is_usable: true,
                is_tunnel: is_tunnel(name),
                link_changes: links.of(name),
                ..Card::default()
            });
            scene.cards.len() - 1
        });
        let card = &mut scene.cards[at];
        if kind == "Link" {
            // A tunnel has no such entry, and neither do some other cards.
            card.is_usable = entry.is_active != Some(false);
        } else {
            card.addresses.extend(entry.addresses());
        }
    }
    scene
}
