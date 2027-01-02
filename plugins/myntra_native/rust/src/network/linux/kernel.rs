use std::io;
use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

use netlink_packet_core::{NLM_F_DUMP, NLM_F_DUMP_INTR, NLM_F_REQUEST, NlasIterator};
use netlink_sys::protocols::NETLINK_ROUTE;
use netlink_sys::{Socket, SocketAddr};
use tokio::io::Interest;
use tokio::io::unix::AsyncFd;

use crate::network::scene::{Address, Card, Route, is_wide};

const GROUPS: libc::c_int = libc::RTMGRP_LINK
    | libc::RTMGRP_IPV4_IFADDR
    | libc::RTMGRP_IPV6_IFADDR
    | libc::RTMGRP_IPV4_ROUTE
    | libc::RTMGRP_IPV6_ROUTE;
const ROOM: usize = 1024 * 1024;
const AT_ONCE: usize = 1024;
/// The kernel says when something changed while it was telling.
const TRIES: usize = 4;

const HEADER: usize = 16;

const IFLA_IFNAME: u16 = 3;
const IFLA_LINKINFO: u16 = 18;
const IFLA_EXT_MASK: u16 = 29;
const IFLA_CARRIER_CHANGES: u16 = 35;
const IFLA_INFO_KIND: u16 = 1;
const WITHOUT_STATISTICS: u32 = 1 << 3;

const IFA_ADDRESS: u16 = 1;
const IFA_LOCAL: u16 = 2;
const IFA_FLAGS: u16 = 8;
const IFA_F_TEMPORARY: u32 = 0x01;
const IFA_F_DADFAILED: u32 = 0x08;
const IFA_F_DEPRECATED: u32 = 0x20;
const IFA_F_TENTATIVE: u32 = 0x40;

/// Only says that there is news. What it is shows when one looks, so nothing is lost
/// when the kernel has more to say than there is room for.
pub struct News(AsyncFd<Socket>);

/// When the room is used up just as the last news is read, there is only the error. Until
/// somebody takes it, the kernel says nothing more.
const NEWS: Interest = Interest::READABLE.add(Interest::ERROR);

impl News {
    pub fn open() -> Result<Self, crate::base::Failure> {
        let open = || -> io::Result<_> {
            let mut socket = Socket::new(NETLINK_ROUTE)?;
            socket.set_non_blocking(true)?;
            socket.set_rx_buf_sz(ROOM as libc::c_int)?;
            socket.bind(&SocketAddr::new(0, GROUPS as u32))?;
            // SAFETY: a socket has the same handle, and has it open, for all of its life.
            Ok(unsafe { AsyncFd::register_with_interest(socket, NEWS) }?)
        };
        open()
            .map(Self)
            .map_err(|error| crate::base::Failure::from_io("network.kernel", &error))
    }

    pub async fn heard(&self) -> io::Result<()> {
        loop {
            let mut ready = self.0.ready(NEWS).await?;
            let mut has_news = false;
            for _ in 0..AT_ONCE {
                match ready.try_io(|socket| skip(socket.get_ref())) {
                    Ok(Ok(())) => has_news = true,
                    Ok(Err(error)) if error.raw_os_error() == Some(libc::ENOBUFS) => {
                        has_news = true;
                    }
                    Ok(Err(error)) => return Err(error),
                    Err(_) => break,
                }
            }
            if has_news {
                return Ok(());
            }
        }
    }
}

fn skip(socket: &Socket) -> io::Result<()> {
    let mut first = [0u8; 1];
    socket.recv(&mut first.as_mut_slice(), libc::MSG_TRUNC)?;
    Ok(())
}

pub fn look() -> io::Result<(Vec<Card>, Vec<Route>)> {
    let socket = Socket::new(NETLINK_ROUTE)?;
    // An answer is there as soon as the question is asked, so this waits for nothing.
    socket.set_non_blocking(true)?;
    // An older kernel gives all routes instead of those asked for.
    let _ = socket.set_netlink_get_strict_chk(true);
    let mut questions = Questions { socket, number: 0 };
    let mut tries = 1;
    loop {
        let (cards, routes, is_whole) = questions.ask_all()?;
        if is_whole || tries == TRIES {
            return Ok((cards, routes));
        }
        tries += 1;
    }
}

struct Questions {
    socket: Socket,
    number: u32,
}

impl Questions {
    fn ask_all(&mut self) -> io::Result<(Vec<Card>, Vec<Route>, bool)> {
        let mut cards = Vec::new();
        let question = [vec![0; 16], attribute(IFLA_EXT_MASK, WITHOUT_STATISTICS)].concat();
        let mut is_whole = self.ask(libc::RTM_GETLINK, &question, |answer| {
            cards.extend(card(answer));
        })?;
        is_whole &= self.ask(libc::RTM_GETADDR, &[0; 8], |answer| {
            if let Some((index, address)) = address(answer)
                && let Some(card) = cards.iter_mut().find(|card| card.id == index)
            {
                card.addresses.push(address);
            }
        })?;
        let mut routes = Vec::new();
        for family in [libc::AF_INET, libc::AF_INET6] {
            let mut question = vec![0; 12];
            question[0] = family as u8;
            question[4] = libc::RT_TABLE_MAIN;
            is_whole &= self.ask_routes(&question, &cards, &mut routes)?;
            question[4] = 0;
            // A VPN often has its routes in a table for itself.
            for card in cards.iter().filter(|card| card.is_tunnel) {
                let of_card = attribute(libc::RTA_OIF, card.id as u32);
                let question = [question.as_slice(), &of_card].concat();
                is_whole &= self.ask_routes(&question, &cards, &mut routes)?;
            }
        }
        Ok((cards, routes, is_whole))
    }

    fn ask_routes(
        &mut self,
        question: &[u8],
        cards: &[Card],
        routes: &mut Vec<Route>,
    ) -> io::Result<bool> {
        let asked = self.ask(libc::RTM_GETROUTE, question, |answer| {
            if let Some(route) = route(answer, cards)
                && !routes.contains(&route)
            {
                routes.push(route);
            }
        });
        match asked {
            // No route was ever in that table, or there is no IPv6 at all.
            Err(error)
                if matches!(
                    error.raw_os_error(),
                    Some(libc::ENOENT | libc::EOPNOTSUPP | libc::EAFNOSUPPORT)
                ) =>
            {
                Ok(true)
            }
            asked => asked,
        }
    }

    /// Whether nothing changed while the kernel was telling.
    fn ask(&mut self, kind: u16, question: &[u8], mut each: impl FnMut(&[u8])) -> io::Result<bool> {
        self.number += 1;
        let length = (HEADER + question.len()) as u32;
        let mut message = Vec::with_capacity(length as usize);
        message.extend(length.to_ne_bytes());
        message.extend(kind.to_ne_bytes());
        message.extend((NLM_F_REQUEST | NLM_F_DUMP).to_ne_bytes());
        message.extend(self.number.to_ne_bytes());
        message.extend(0u32.to_ne_bytes());
        message.extend(question);
        self.socket.send_to(&message, &SocketAddr::new(0, 0), 0)?;
        let mut is_whole = true;
        loop {
            let (answers, _) = self.socket.recv_from_full()?;
            let mut rest = answers.as_slice();
            while let Some((answer, next)) = Answer::read(rest) {
                rest = next;
                if answer.number != self.number {
                    continue;
                }
                is_whole &= answer.flags & NLM_F_DUMP_INTR == 0;
                match answer.kind {
                    DONE | ERROR => {
                        // The kernel writes its errors with a minus.
                        let code = number(answer.content, 0).unwrap_or_default() as i32;
                        return if code < 0 {
                            Err(io::Error::from_raw_os_error(-code))
                        } else {
                            Ok(is_whole)
                        };
                    }
                    _ => each(answer.content),
                }
            }
        }
    }
}

const ERROR: u16 = libc::NLMSG_ERROR as u16;
const DONE: u16 = libc::NLMSG_DONE as u16;

struct Answer<'a> {
    kind: u16,
    flags: u16,
    number: u32,
    content: &'a [u8],
}

impl<'a> Answer<'a> {
    fn read(bytes: &'a [u8]) -> Option<(Self, &'a [u8])> {
        let length = number(bytes, 0)? as usize;
        let answer = Self {
            kind: short(bytes, 4)?,
            flags: short(bytes, 6)?,
            number: number(bytes, 8)?,
            content: bytes.get(HEADER..length)?,
        };
        let next = bytes.get(length.next_multiple_of(4)..).unwrap_or(&[]);
        Some((answer, next))
    }
}

fn attribute(kind: u16, value: u32) -> Vec<u8> {
    let mut attribute = Vec::with_capacity(8);
    attribute.extend(8u16.to_ne_bytes());
    attribute.extend(kind.to_ne_bytes());
    attribute.extend(value.to_ne_bytes());
    attribute
}

fn short(bytes: &[u8], at: usize) -> Option<u16> {
    Some(u16::from_ne_bytes(bytes.get(at..at + 2)?.try_into().ok()?))
}

fn number(bytes: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_ne_bytes(bytes.get(at..at + 4)?.try_into().ok()?))
}

fn ip(bytes: &[u8]) -> Option<IpAddr> {
    if let Ok(bytes) = <[u8; 4]>::try_from(bytes) {
        return Some(Ipv4Addr::from(bytes).into());
    }
    Some(Ipv6Addr::from(<[u8; 16]>::try_from(bytes).ok()?).into())
}

/// By number, as far as they can be read. What a driver adds of its own is no reason to
/// see nothing at all.
fn attributes(bytes: Option<&[u8]>) -> impl Iterator<Item = (u16, &[u8])> {
    bytes
        .and_then(|bytes| NlasIterator::new(bytes).ok())
        .into_iter()
        .flatten()
        .map(|attribute| (attribute.kind_bare(), attribute.value()))
}

fn card(answer: &[u8]) -> Option<Card> {
    const ON: libc::c_int = libc::IFF_UP | libc::IFF_RUNNING | libc::IFF_LOWER_UP;
    let hardware = short(answer, 2)?;
    let flags = number(answer, 8)? as libc::c_int;
    let mut card = Card {
        id: number(answer, 4)?.into(),
        is_usable: flags & ON == ON,
        ..Card::default()
    };
    let mut kind = None;
    for (number_of, value) in attributes(answer.get(16..)) {
        match number_of {
            IFLA_IFNAME => card.name = text(value),
            IFLA_CARRIER_CHANGES => card.link_changes = number(value, 0)?,
            IFLA_LINKINFO => {
                kind = attributes(Some(value))
                    .find(|(number_of, _)| *number_of == IFLA_INFO_KIND)
                    .map(|(_, value)| text(value));
            }
            _ => {}
        }
    }
    // Some modems have no kind of hardware either, but nobody has made them up.
    card.is_tunnel = hardware == libc::ARPHRD_PPP
        || (hardware == libc::ARPHRD_NONE && kind.is_some())
        || kind.as_deref() == Some("tun");
    Some(card)
}

fn text(bytes: &[u8]) -> String {
    let end = bytes.iter().position(|&byte| byte == 0);
    String::from_utf8_lossy(&bytes[..end.unwrap_or(bytes.len())]).into_owned()
}

/// The number of the card, and the address unless it is one that the computer makes up
/// for a day and drops again, or that cannot be used yet or any more.
fn address(answer: &[u8]) -> Option<(u64, Address)> {
    const LEFT_OUT: u32 = IFA_F_TEMPORARY | IFA_F_DADFAILED | IFA_F_DEPRECATED | IFA_F_TENTATIVE;
    let is_ipv6 = i32::from(*answer.first()?) == libc::AF_INET6;
    let prefix = *answer.get(1)?;
    let mut flags = u32::from(*answer.get(2)?);
    let index = number(answer, 4)?;
    let mut given = None;
    let mut local = None;
    for (number_of, value) in attributes(answer.get(8..)) {
        match number_of {
            IFA_ADDRESS => given = ip(value),
            IFA_LOCAL => local = ip(value),
            IFA_FLAGS => flags = number(value, 0)?,
            _ => {}
        }
    }
    if is_ipv6 && flags & LEFT_OUT != 0 {
        return None;
    }
    let ip = local.or(given)?;
    Some((index.into(), Address { ip, prefix }))
}

fn route(answer: &[u8], cards: &[Card]) -> Option<Route> {
    const DEAD: u32 = 1;
    let is_ipv6 = match i32::from(*answer.first()?) {
        libc::AF_INET => false,
        libc::AF_INET6 => true,
        _ => return None,
    };
    let prefix = *answer.get(1)?;
    let mut table = u32::from(*answer.get(4)?);
    if *answer.get(7)? != libc::RTN_UNICAST || number(answer, 8)? & DEAD != 0 {
        return None;
    }
    let mut destination = if is_ipv6 {
        Ipv6Addr::UNSPECIFIED.into()
    } else {
        Ipv4Addr::UNSPECIFIED.into()
    };
    let mut way = Way::default();
    let mut metric = 0;
    for (number_of, value) in attributes(answer.get(12..)) {
        match number_of {
            libc::RTA_DST => destination = ip(value)?,
            libc::RTA_PRIORITY => metric = number(value, 0)?,
            libc::RTA_TABLE => table = number(value, 0)?,
            // Several ways at once: a length, two things of no interest and the card.
            libc::RTA_MULTIPATH => {
                way.index = number(value, 4);
                let length = usize::from(short(value, 0)?);
                for (number_of, value) in attributes(value.get(8..length)) {
                    way.read(number_of, value);
                }
            }
            _ => way.read(number_of, value),
        }
    }
    if !is_wide(destination, prefix) {
        return None;
    }
    let index = u64::from(way.index?);
    let card = cards.iter().find(|card| card.id == index)?;
    let is_main = table == u32::from(libc::RT_TABLE_MAIN);
    (is_main || card.is_tunnel).then(|| Route {
        is_ipv6,
        prefix,
        card: card.name.clone(),
        gateway: way.gateway.map(|gateway| gateway.to_string()),
        metric,
        is_main,
    })
}

#[derive(Default)]
struct Way {
    index: Option<u32>,
    gateway: Option<IpAddr>,
}

impl Way {
    fn read(&mut self, number_of: u16, value: &[u8]) {
        const RTA_VIA: u16 = 18;
        match number_of {
            libc::RTA_OIF => self.index = number(value, 0),
            libc::RTA_GATEWAY => self.gateway = ip(value),
            // A router of the other family, after two bytes that say which.
            RTA_VIA => self.gateway = value.get(2..).and_then(ip),
            _ => {}
        }
    }
}
