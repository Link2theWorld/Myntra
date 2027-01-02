use std::net::{IpAddr, Ipv6Addr};
use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{ERROR_NOT_FOUND, ERROR_SUCCESS};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    FreeMibTable, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_MULTICAST, GetIpForwardTable2, IF_TYPE_PPP,
    IF_TYPE_PROP_VIRTUAL, IF_TYPE_TUNNEL, IP_ADAPTER_ADDRESSES_LH, IP_ADAPTER_UNICAST_ADDRESS_LH,
    MIB_IPFORWARD_ROW2, MIB_IPFORWARD_TABLE2,
};
use windows_sys::Win32::NetworkManagement::Ndis::{
    IfOperStatusUp, TUNNEL_TYPE_6TO4, TUNNEL_TYPE_IPHTTPS, TUNNEL_TYPE_ISATAP, TUNNEL_TYPE_TEREDO,
};
use windows_sys::Win32::Networking::WinSock::{
    AF_UNSPEC, IpDadStatePreferred, IpSuffixOriginRandom, SOCKADDR_INET, SOCKET_ADDRESS,
};

use crate::base::{Failure, FailureKind, win};
use crate::network::scene::{Address, Card, Route, Scene, is_wide};

pub fn read() -> Result<Scene, Failure> {
    let adapters = win::Adapters::read(GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST)
        .map_err(|status| failed("network.cards", status))?;
    let listed: Vec<Listed> = adapters.iter().filter_map(Listed::read).collect();
    let routes = Table::read()?
        .rows()
        .iter()
        .filter_map(|row| route(row, &listed))
        .collect();
    Ok(Scene {
        cards: listed.into_iter().map(|listed| listed.card).collect(),
        routes,
        servers: Vec::new(),
    })
}

fn failed(code: &'static str, status: u32) -> Failure {
    Failure::new(FailureKind::Other, code).with_os_code(status as i32)
}

struct Listed {
    card: Card,
    /// Added to that of each route over the card, for IPv4 and for IPv6.
    metrics: [u32; 2],
}

impl Listed {
    /// None for a card that Windows makes up to get IPv6 through an IPv4 network.
    fn read(adapter: &IP_ADAPTER_ADDRESSES_LH) -> Option<Self> {
        if matches!(
            adapter.TunnelType,
            TUNNEL_TYPE_6TO4 | TUNNEL_TYPE_IPHTTPS | TUNNEL_TYPE_ISATAP | TUNNEL_TYPE_TEREDO
        ) {
            return None;
        }
        // SAFETY: both are nul-terminated strings in the memory of the adapters.
        let (name, description) = unsafe {
            (
                win::text_at(adapter.FriendlyName),
                win::text_at(adapter.Description),
            )
        };
        let card = Card {
            name,
            // SAFETY: every view of the union covers the same eight bytes.
            id: unsafe { adapter.Luid.Value },
            // Without a cable the addresses and the routes stay, and only this changes.
            is_usable: adapter.OperStatus == IfOperStatusUp,
            is_tunnel: matches!(
                adapter.IfType,
                IF_TYPE_PPP | IF_TYPE_PROP_VIRTUAL | IF_TYPE_TUNNEL
            ) || description.starts_with("TAP-"),
            link_changes: 0,
            addresses: addresses(adapter),
            servers: servers(adapter),
        };
        Some(Self {
            card,
            metrics: [adapter.Ipv4Metric, adapter.Ipv6Metric],
        })
    }
}

fn addresses(adapter: &IP_ADAPTER_ADDRESSES_LH) -> Vec<Address> {
    let mut addresses = Vec::new();
    // SAFETY: null, or an entry in the memory of the adapters, like each that follows.
    let mut next = unsafe { adapter.FirstUnicastAddress.as_ref() };
    while let Some(entry) = next {
        addresses.extend(address(entry));
        // SAFETY: as above.
        next = unsafe { entry.Next.as_ref() };
    }
    addresses
}

/// Windows makes up two addresses in each network, drops one of them every day, and does
/// not say which. So of these only the network counts.
fn address(entry: &IP_ADAPTER_UNICAST_ADDRESS_LH) -> Option<Address> {
    const NETWORK: u8 = 64;
    if entry.DadState != IpDadStatePreferred {
        return None;
    }
    // SAFETY: the system says how long the address is that it points to.
    let ip = unsafe { win::socket_address(&entry.Address) }?;
    match ip {
        IpAddr::V6(ip) if entry.SuffixOrigin == IpSuffixOriginRandom => Some(Address {
            ip: Ipv6Addr::from_bits(ip.to_bits() & !u128::from(u64::MAX)).into(),
            prefix: NETWORK,
        }),
        _ => Some(Address {
            ip,
            prefix: entry.OnLinkPrefixLength,
        }),
    }
}

fn servers(adapter: &IP_ADAPTER_ADDRESSES_LH) -> Vec<String> {
    let mut servers = Vec::new();
    // SAFETY: null, or an entry in the memory of the adapters, like each that follows.
    let mut next = unsafe { adapter.FirstDnsServerAddress.as_ref() };
    while let Some(entry) = next {
        // SAFETY: the system says how long the address is that it points to.
        let ip = unsafe { win::socket_address(&entry.Address) };
        servers.extend(ip.map(|ip| ip.to_string()));
        // SAFETY: as above.
        next = unsafe { entry.Next.as_ref() };
    }
    servers
}

struct Table(*const MIB_IPFORWARD_TABLE2);

impl Table {
    fn read() -> Result<Self, Failure> {
        let mut table = null_mut();
        // SAFETY: the pointer outlives the call.
        match unsafe { GetIpForwardTable2(AF_UNSPEC, &mut table) } {
            ERROR_SUCCESS => Ok(Self(table)),
            ERROR_NOT_FOUND => Ok(Self(std::ptr::null())),
            status => Err(failed("network.routes", status)),
        }
    }

    fn rows(&self) -> &[MIB_IPFORWARD_ROW2] {
        // SAFETY: null, or a table that the system has filled in and that lives until
        // this is dropped.
        let Some(table) = (unsafe { self.0.as_ref() }) else {
            return &[];
        };
        // SAFETY: that many rows follow each other, and the first is in the structure.
        unsafe {
            std::slice::from_raw_parts(
                (&raw const (*self.0).Table).cast::<MIB_IPFORWARD_ROW2>(),
                table.NumEntries as usize,
            )
        }
    }
}

impl Drop for Table {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: it came from the system and nobody uses it any more.
            unsafe { FreeMibTable(self.0.cast()) };
        }
    }
}

fn route(row: &MIB_IPFORWARD_ROW2, cards: &[Listed]) -> Option<Route> {
    let destination = ip(&row.DestinationPrefix.Prefix)?;
    let prefix = row.DestinationPrefix.PrefixLength;
    if !is_wide(destination, prefix) {
        return None;
    }
    // SAFETY: every view of the union covers the same eight bytes.
    let id = unsafe { row.InterfaceLuid.Value };
    let listed = cards.iter().find(|listed| listed.card.id == id)?;
    let is_ipv6 = destination.is_ipv6();
    // It is there before Windows has found out whether the address is free, and does
    // not work until then.
    let addresses = &listed.card.addresses;
    if !addresses
        .iter()
        .any(|address| address.ip.is_ipv6() == is_ipv6)
    {
        return None;
    }
    let gateway = ip(&row.NextHop).filter(|gateway| !gateway.is_unspecified());
    Some(Route {
        is_ipv6,
        prefix,
        card: listed.card.name.clone(),
        gateway: gateway.map(|gateway| gateway.to_string()),
        metric: row
            .Metric
            .saturating_add(listed.metrics[usize::from(is_ipv6)]),
        is_main: true,
    })
}

fn ip(address: &SOCKADDR_INET) -> Option<IpAddr> {
    let address = SOCKET_ADDRESS {
        lpSockaddr: (&raw const *address).cast_mut().cast(),
        iSockaddrLength: size_of::<SOCKADDR_INET>() as i32,
    };
    // SAFETY: it points to as many bytes as it says, and they are only read.
    unsafe { win::socket_address(&address) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows_sys::Win32::Networking::WinSock::{
        AF_INET, AF_INET6, IpDadStateTentative, IpSuffixOriginDhcp, SOCKADDR_IN6,
    };

    #[test]
    fn the_address_of_today_is_not_another_network() {
        let at = |ip: &str, suffix, state| {
            let mut socket = SOCKADDR_IN6 {
                sin6_family: AF_INET6,
                ..Default::default()
            };
            socket.sin6_addr.u.Byte = ip.parse::<Ipv6Addr>().unwrap().octets();
            address(&IP_ADAPTER_UNICAST_ADDRESS_LH {
                Address: SOCKET_ADDRESS {
                    lpSockaddr: (&raw mut socket).cast(),
                    iSockaddrLength: size_of::<SOCKADDR_IN6>() as i32,
                },
                SuffixOrigin: suffix,
                DadState: state,
                OnLinkPrefixLength: 128,
                ..Default::default()
            })
        };
        let random = |ip| at(ip, IpSuffixOriginRandom, IpDadStatePreferred);
        assert!(random("2001:db8::1").is_some());
        assert_eq!(random("2001:db8::1"), random("2001:db8::abcd:2"));
        assert_ne!(random("2001:db8::1"), random("2001:db8:1::1"));
        let given = |ip| at(ip, IpSuffixOriginDhcp, IpDadStatePreferred);
        assert_ne!(given("2001:db8::1"), given("2001:db8::2"));
        assert_eq!(
            at("2001:db8::1", IpSuffixOriginDhcp, IpDadStateTentative),
            None
        );
    }

    #[test]
    fn a_way_out_without_an_address_does_not_work_yet() {
        let mut row = MIB_IPFORWARD_ROW2::default();
        row.DestinationPrefix.Prefix.si_family = AF_INET;
        row.NextHop.si_family = AF_INET;
        row.InterfaceLuid.Value = 7;
        let card = |addresses| {
            [Listed {
                card: Card {
                    id: 7,
                    addresses,
                    ..Card::default()
                },
                metrics: [5, 5],
            }]
        };
        let address = |ip: &str| Address {
            ip: ip.parse().unwrap(),
            prefix: 24,
        };
        assert_eq!(route(&row, &card(vec![])), None);
        assert_eq!(route(&row, &card(vec![address("fe80::1")])), None);
        let found = route(&row, &card(vec![address("192.168.1.2")])).unwrap();
        assert_eq!((found.metric, found.prefix), (5, 0));
    }

    #[test]
    fn the_cards_and_routes_of_this_computer_can_be_read() {
        let scene = read().unwrap();
        assert!(!scene.cards.is_empty());
        for route in &scene.routes {
            assert!(route.prefix <= 8);
            assert!(scene.cards.iter().any(|card| card.name == route.card));
        }
    }
}
