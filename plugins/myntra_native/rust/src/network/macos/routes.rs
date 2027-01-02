use std::ffi::{CStr, c_int};
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use std::ptr::null_mut;

use super::store::is_tunnel;
use crate::base::Failure;
use crate::network::scene::{Route, is_wide};

/// The table grows between the two calls when somebody opens connections.
const TRIES: usize = 4;
const DESTINATION: usize = 0;
const GATEWAY: usize = 1;
const MASK: usize = 2;

pub fn read() -> Result<Vec<Route>, Failure> {
    let mut routes = Vec::new();
    for family in [libc::AF_INET, libc::AF_INET6] {
        let table = dump(family)?;
        routes.extend(wide(&table, family == libc::AF_INET6, name_of));
    }
    Ok(routes)
}

fn dump(family: c_int) -> Result<Vec<u8>, Failure> {
    let mut question = [
        libc::CTL_NET,
        libc::PF_ROUTE,
        0,
        family,
        libc::NET_RT_DUMP,
        0,
    ];
    let mut ask = |into: *mut u8, size: &mut usize| {
        // SAFETY: `size` is the size of what `into` points to; with a null one the call
        // only says how much there is.
        let status = unsafe {
            libc::sysctl(
                question.as_mut_ptr(),
                question.len() as u32,
                into.cast(),
                size,
                null_mut(),
                0,
            )
        };
        (status == 0)
            .then_some(())
            .ok_or_else(|| Failure::last_os("network.routes"))
    };
    let mut last = Ok(Vec::new());
    for _ in 0..TRIES {
        let mut size = 0;
        ask(null_mut(), &mut size)?;
        let mut table = vec![0; size + size / 4 + 1024];
        size = table.len();
        last = ask(table.as_mut_ptr(), &mut size).map(|()| {
            table.truncate(size);
            table
        });
        if last.is_ok() {
            break;
        }
    }
    last
}

fn name_of(index: u16) -> Option<String> {
    let mut name = [0; libc::IF_NAMESIZE];
    // SAFETY: the buffer has the size that the function asks for.
    let found = unsafe { libc::if_indextoname(index.into(), name.as_mut_ptr()) };
    (!found.is_null()).then(|| {
        // SAFETY: a call that succeeds leaves a nul-terminated string.
        unsafe { CStr::from_ptr(name.as_ptr()) }
            .to_string_lossy()
            .into_owned()
    })
}

/// A row is a header and then the addresses that the header announces, each with its
/// length first and on a multiple of four bytes.
fn wide(table: &[u8], is_ipv6: bool, name_of: impl Fn(u16) -> Option<String>) -> Vec<Route> {
    let mut routes = Vec::new();
    let mut rest = table;
    while let Some(header) = Header::read(rest) {
        let Some((row, next)) = rest.split_at_checked(header.length) else {
            break;
        };
        rest = next;
        routes.extend(route(&header, row, is_ipv6, &name_of));
    }
    routes
}

struct Header {
    length: usize,
    index: u16,
    flags: c_int,
    addresses: c_int,
}

impl Header {
    fn read(row: &[u8]) -> Option<Self> {
        if row.len() < size_of::<libc::rt_msghdr>() {
            return None;
        }
        // SAFETY: there are enough bytes, and any of them are valid.
        let header = unsafe { row.as_ptr().cast::<libc::rt_msghdr>().read_unaligned() };
        let length = usize::from(header.rtm_msglen);
        (length >= size_of::<libc::rt_msghdr>()).then_some(Self {
            length,
            index: header.rtm_index,
            flags: header.rtm_flags,
            addresses: header.rtm_addrs,
        })
    }
}

fn route(
    header: &Header,
    row: &[u8],
    is_ipv6: bool,
    name_of: impl Fn(u16) -> Option<String>,
) -> Option<Route> {
    const USELESS: c_int = libc::RTF_REJECT | libc::RTF_BLACKHOLE | libc::RTF_HOST;
    if header.flags & USELESS != 0 || header.flags & libc::RTF_UP == 0 {
        return None;
    }
    let mut parts: [&[u8]; 3] = [&[]; 3];
    let mut rest = row.get(size_of::<libc::rt_msghdr>()..)?;
    for (at, part) in parts.iter_mut().enumerate() {
        if header.addresses & (1 << at) == 0 {
            continue;
        }
        let length = usize::from(*rest.first()?);
        *part = rest.get(..length)?;
        rest = rest.get(length.max(1).next_multiple_of(4)..).unwrap_or(&[]);
    }
    let destination = ip(parts[DESTINATION], is_ipv6);
    let prefix = prefix(parts[MASK], is_ipv6);
    if !is_wide(destination, prefix) {
        return None;
    }
    let card = name_of(header.index)?;
    // One that is bound to its card is there for when that card is asked for. Of a
    // network it is the only trace while a VPN has the default route; but the system has
    // tunnels of its own, and each comes with one that no traffic takes by itself.
    let is_bound = header.flags & libc::RTF_IFSCOPE != 0;
    if is_bound && is_tunnel(&card) {
        return None;
    }
    let has_gateway = header.flags & libc::RTF_GATEWAY != 0;
    Some(Route {
        is_ipv6,
        prefix,
        card,
        gateway: has_gateway.then(|| ip(parts[GATEWAY], is_ipv6).to_string()),
        metric: u32::from(is_bound),
        is_main: true,
    })
}

/// Missing bytes at the end are zero.
fn bytes<const N: usize>(address: &[u8], offset: usize) -> [u8; N] {
    let mut bytes = [0; N];
    for (byte, given) in bytes.iter_mut().zip(address.iter().skip(offset)) {
        *byte = *given;
    }
    bytes
}

fn ip(address: &[u8], is_ipv6: bool) -> IpAddr {
    if is_ipv6 {
        let mut bytes: [u8; 16] = bytes(address, 8);
        // The kernel keeps the number of the card in the middle of these.
        if bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80 {
            bytes[2..4].fill(0);
        }
        Ipv6Addr::from(bytes).into()
    } else {
        Ipv4Addr::from(bytes::<4>(address, 4)).into()
    }
}

fn prefix(mask: &[u8], is_ipv6: bool) -> u8 {
    let ones = if is_ipv6 {
        u128::from_be_bytes(bytes(mask, 8)).leading_ones()
    } else {
        u32::from_be_bytes(bytes(mask, 4)).leading_ones()
    };
    ones as u8
}

/// The store does not have those of tunnels.
pub fn prefixes() -> Vec<(IpAddr, u8)> {
    let mut first = null_mut();
    // SAFETY: the pointer outlives the call.
    if unsafe { libc::getifaddrs(&mut first) } != 0 {
        return Vec::new();
    }
    let mut prefixes = Vec::new();
    // SAFETY: null, or an entry of the list, like each that follows.
    let mut next = unsafe { first.as_ref() };
    while let Some(entry) = next {
        // SAFETY: null, or an address in the memory of the list.
        let (address, mask) = unsafe { (raw(entry.ifa_addr), raw(entry.ifa_netmask)) };
        if address.get(1) == Some(&(libc::AF_INET as u8)) {
            prefixes.push((ip(address, false), prefix(mask, false)));
        }
        // SAFETY: as above.
        next = unsafe { entry.ifa_next.as_ref() };
    }
    // SAFETY: it came from the system, and nothing of it is used any more.
    unsafe { libc::freeifaddrs(first) };
    prefixes
}

/// # Safety
/// It is null, or an address that outlives the result.
unsafe fn raw<'a>(address: *const libc::sockaddr) -> &'a [u8] {
    if address.is_null() {
        return &[];
    }
    // SAFETY: the first byte of an address is its length.
    unsafe { std::slice::from_raw_parts(address.cast(), usize::from((*address).sa_len)) }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_prefix_of_an_address_comes_from_the_kernel() {
        let local = IpAddr::V4(Ipv4Addr::LOCALHOST);
        assert!(prefixes().contains(&(local, 8)));
    }

    /// A row with the addresses as the kernel writes them.
    fn row(index: u16, flags: c_int, parts: [&[u8]; 3]) -> Vec<u8> {
        // SAFETY: a structure of numbers may be all zeros.
        let mut header: libc::rt_msghdr = unsafe { std::mem::zeroed() };
        let mut addresses = Vec::new();
        for part in parts {
            let start = addresses.len();
            addresses.extend_from_slice(part);
            addresses.resize(start + part.len().max(1).next_multiple_of(4), 0);
        }
        header.rtm_msglen = (size_of::<libc::rt_msghdr>() + addresses.len()) as u16;
        header.rtm_index = index;
        header.rtm_flags = flags | libc::RTF_UP;
        header.rtm_addrs = 0b111;
        // SAFETY: the structure has no gaps and lives through the copy.
        let bytes = unsafe {
            std::slice::from_raw_parts(
                (&raw const header).cast::<u8>(),
                size_of::<libc::rt_msghdr>(),
            )
        };
        [bytes, &addresses].concat()
    }

    fn named(index: u16) -> Option<String> {
        Some(format!("card{index}"))
    }

    fn ipv4(address: [u8; 4]) -> [u8; 16] {
        let mut bytes = [0; 16];
        bytes[0] = 16;
        bytes[1] = libc::AF_INET as u8;
        bytes[4..8].copy_from_slice(&address);
        bytes
    }

    #[test]
    fn the_default_route_has_no_mask_at_all() {
        let table = row(
            4,
            libc::RTF_GATEWAY,
            [&ipv4([0; 4]), &ipv4([192, 168, 1, 1]), &[]],
        );
        let routes = wide(&table, false, named);
        assert_eq!(routes.len(), 1);
        assert_eq!(routes[0].card, "card4");
        assert_eq!(routes[0].prefix, 0);
        assert_eq!(routes[0].gateway.as_deref(), Some("192.168.1.1"));
        assert_eq!(routes[0].metric, 0);
    }

    #[test]
    fn half_of_the_internet_is_wide_and_a_home_network_is_not() {
        let mut card = [0; 20];
        card[..3].copy_from_slice(&[20, 18, 9]);
        let table = [
            row(9, 0, [&ipv4([64, 0, 0, 0]), &card, &[5, 0, 0, 0, 0xc0]]),
            row(
                4,
                0,
                [&ipv4([192, 168, 0, 0]), &card, &[6, 0, 0, 0, 255, 255]],
            ),
        ]
        .concat();
        let table = [
            table,
            row(
                7,
                libc::RTF_IFSCOPE,
                [&ipv4([0; 4]), &ipv4([10, 0, 0, 1]), &[]],
            ),
        ];
        let routes = wide(&table.concat(), false, named);
        let found: Vec<_> = routes
            .iter()
            .map(|route| (route.card.as_str(), route.prefix, route.metric))
            .collect();
        assert_eq!(found, [("card9", 2, 0), ("card7", 0, 1)]);
        assert_eq!(routes[0].gateway, None);
    }

    #[test]
    fn the_tunnels_of_the_system_itself_are_no_vpn() {
        let bound = libc::RTF_GATEWAY | libc::RTF_IFSCOPE;
        let parts: [&[u8]; 3] = [&ipv4([0; 4]), &ipv4([10, 0, 0, 1]), &[]];
        let named = |_| Some("utun3".to_owned());
        assert_eq!(wide(&row(3, bound, parts), false, named), []);
        assert_eq!(
            wide(&row(3, libc::RTF_GATEWAY, parts), false, named).len(),
            1
        );
    }

    #[test]
    fn a_router_has_the_same_address_on_every_card() {
        let mut router = [0; 28];
        router[0] = 28;
        router[1] = libc::AF_INET6 as u8;
        router[8..12].copy_from_slice(&[0xfe, 0x80, 0, 14]);
        router[23] = 1;
        let mut anywhere = [0; 28];
        anywhere[0] = 28;
        let table = row(14, libc::RTF_GATEWAY, [&anywhere, &router, &[]]);
        let routes = wide(&table, true, named);
        assert_eq!(routes[0].gateway.as_deref(), Some("fe80::1"));
    }

    #[test]
    fn a_table_that_breaks_off_gives_what_was_whole() {
        let whole = row(4, 0, [&ipv4([0; 4]), &ipv4([10, 0, 0, 1]), &[]]);
        for length in 0..whole.len() {
            let table = [&whole, &whole[..length]].concat();
            assert_eq!(wide(&table, false, named).len(), 1, "{length}");
        }
    }

    #[test]
    fn the_table_of_this_computer_can_be_read() {
        for route in read().unwrap() {
            assert!(route.prefix <= 8);
            assert!(!route.card.is_empty());
        }
    }
}
