//! The user keeps one list of what goes past the proxy, and every system reads another
//! way of writing it.

use std::net::{IpAddr, Ipv4Addr};

use super::layout::Layout;

const LOCAL_NAMES: &str = "<local>";

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Translated {
    pub entries: Vec<String>,
    /// What this system has no way of saying.
    pub dropped: Vec<String>,
}

pub fn translate(layout: Layout, list: &[String]) -> Translated {
    let mut result = Translated::default();
    for entry in list.iter().flat_map(|text| split(text)) {
        match translate_one(layout, entry) {
            Some(entries) => {
                for entry in entries {
                    if !result.entries.contains(&entry) {
                        result.entries.push(entry);
                    }
                }
            }
            None if result.dropped.iter().any(|dropped| dropped == entry) => {}
            None => result.dropped.push(entry.to_owned()),
        }
    }
    result
}

/// One of these inside an entry would end it on some system, and there begin another.
fn split(text: &str) -> impl Iterator<Item = &str> {
    text.split([';', ',', ' ', '\t', '\r', '\n'])
        .map(|entry| entry.trim_end_matches('/'))
        .filter(|entry| !entry.is_empty())
}

fn translate_one(layout: Layout, entry: &str) -> Option<Vec<String>> {
    let one = |text: String| Some(vec![text]);
    if entry.eq_ignore_ascii_case(LOCAL_NAMES) {
        return match layout {
            Layout::Windows => one(LOCAL_NAMES.to_owned()),
            _ => Some(Vec::new()),
        };
    }
    if let Some(address) = bare_address(entry) {
        return match address {
            IpAddr::V6(address) if layout == Layout::Windows => one(format!("[{address}]")),
            _ => one(address.to_string()),
        };
    }
    if let Some((octets, length)) = wildcard_address(entry) {
        return match layout {
            Layout::Mac | Layout::Windows => one(entry.to_owned()),
            Layout::Gnome | Layout::Kde => one(format!("{}/{length}", Ipv4Addr::from(octets))),
        };
    }
    if let Some((address, length)) = network(entry) {
        return match (layout, address) {
            (Layout::Windows, IpAddr::V4(address)) => Some(wildcards(address, length)),
            (Layout::Windows, IpAddr::V6(_)) => None,
            _ => one(entry.to_owned()),
        };
    }
    if entry.contains('/') && !entry.contains("://") {
        return None;
    }
    let domain = entry.strip_prefix('*').unwrap_or(entry);
    if let Some(name) = domain.strip_prefix('.')
        && !name.is_empty()
        && !name.contains('*')
    {
        return match layout {
            Layout::Kde => one(format!(".{name}")),
            _ => one(format!("*.{name}")),
        };
    }
    match layout {
        Layout::Gnome | Layout::Kde if entry.contains('*') => None,
        _ => one(entry.to_owned()),
    }
}

fn bare_address(entry: &str) -> Option<IpAddr> {
    let inside = entry
        .strip_prefix('[')
        .and_then(|rest| rest.strip_suffix(']'))
        .unwrap_or(entry);
    inside.parse().ok()
}

/// `10.*`, `10.0.*` and `10.*.*.*`, with the length of the network they stand for.
fn wildcard_address(entry: &str) -> Option<([u8; 4], usize)> {
    let parts: Vec<&str> = entry.split('.').collect();
    let known = parts.iter().take_while(|&&part| part != "*").count();
    let is_address = (1..4).contains(&known)
        && known < parts.len()
        && parts.len() <= 4
        && parts[known..].iter().all(|&part| part == "*");
    if !is_address {
        return None;
    }
    let mut octets = [0; 4];
    for (octet, part) in octets.iter_mut().zip(&parts[..known]) {
        *octet = part.parse().ok()?;
    }
    Some((octets, known * 8))
}

fn network(entry: &str) -> Option<(IpAddr, u32)> {
    let (address, length) = entry.split_once('/')?;
    let address = bare_address(address)?;
    let length = length.parse().ok()?;
    let longest = if address.is_ipv4() { 32 } else { 128 };
    (length <= longest).then_some((address, length))
}

/// Windows only knows whole octets, so what lies in between is written out. That is
/// never more than 128 entries.
fn wildcards(address: Ipv4Addr, length: u32) -> Vec<String> {
    if length == 0 {
        return vec!["*".to_owned()];
    }
    let octets = address.octets();
    let last = (length as usize - 1) / 8;
    let spare = (last as u32 + 1) * 8 - length;
    let first = octets[last] & (0xff_u16 << spare) as u8;
    let fixed: String = octets[..last]
        .iter()
        .map(|octet| format!("{octet}."))
        .collect();
    let rest = if last < 3 { ".*" } else { "" };
    (0..1_u16 << spare)
        .map(|step| format!("{fixed}{}{rest}", first + step as u8))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const EVERY: [Layout; 4] = [Layout::Windows, Layout::Mac, Layout::Gnome, Layout::Kde];

    fn on(layout: Layout, list: &[&str]) -> Translated {
        let list: Vec<String> = list.iter().map(|&entry| entry.to_owned()).collect();
        translate(layout, &list)
    }

    fn entries(layout: Layout, list: &[&str]) -> Vec<String> {
        let translated = on(layout, list);
        assert_eq!(translated.dropped, [""; 0], "{layout:?}");
        translated.entries
    }

    #[test]
    fn every_way_of_writing_an_entry_arrives_in_the_way_of_the_system() {
        let table = [
            ("localhost", ["localhost"; 4]),
            ("*.local", ["*.local", "*.local", "*.local", ".local"]),
            (".corp", ["*.corp", "*.corp", "*.corp", ".corp"]),
            ("10.*", ["10.*", "10.*", "10.0.0.0/8", "10.0.0.0/8"]),
            ("127.*", ["127.*", "127.*", "127.0.0.0/8", "127.0.0.0/8"]),
            (
                "172.16.*",
                ["172.16.*", "172.16.*", "172.16.0.0/16", "172.16.0.0/16"],
            ),
            (
                "192.168.1.*",
                [
                    "192.168.1.*",
                    "192.168.1.*",
                    "192.168.1.0/24",
                    "192.168.1.0/24",
                ],
            ),
            (
                "10.0.0.0/8",
                ["10.*", "10.0.0.0/8", "10.0.0.0/8", "10.0.0.0/8"],
            ),
            ("192.0.2.7", ["192.0.2.7"; 4]),
            (
                "192.0.2.7/32",
                ["192.0.2.7", "192.0.2.7/32", "192.0.2.7/32", "192.0.2.7/32"],
            ),
            ("fd00::1", ["[fd00::1]", "fd00::1", "fd00::1", "fd00::1"]),
            ("[fd00::1]", ["[fd00::1]", "fd00::1", "fd00::1", "fd00::1"]),
            ("a.example", ["a.example"; 4]),
        ];
        for (entry, expected) in table {
            for (layout, expected) in EVERY.into_iter().zip(expected) {
                assert_eq!(entries(layout, &[entry]), [expected], "{entry} {layout:?}");
            }
        }
    }

    #[test]
    fn names_without_a_dot_are_a_thing_of_windows() {
        assert_eq!(entries(Layout::Windows, &["<LOCAL>"]), ["<local>"]);
        for layout in [Layout::Mac, Layout::Gnome, Layout::Kde] {
            assert_eq!(entries(layout, &["<local>"]), [""; 0]);
        }
    }

    #[test]
    fn a_network_that_ends_inside_an_octet_is_written_out_for_windows() {
        let list = entries(Layout::Windows, &["172.16.0.0/12"]);
        assert_eq!(list.len(), 16);
        assert_eq!(list[0], "172.16.*");
        assert_eq!(list[15], "172.31.*");
        let list = entries(Layout::Windows, &["192.0.2.130/30"]);
        assert_eq!(
            list,
            ["192.0.2.128", "192.0.2.129", "192.0.2.130", "192.0.2.131"]
        );
        assert_eq!(entries(Layout::Windows, &["128.0.0.0/1"]).len(), 128);
        assert_eq!(entries(Layout::Windows, &["0.0.0.0/0"]), ["*"]);
    }

    #[test]
    fn what_cannot_be_said_is_dropped_and_told_and_the_rest_stays() {
        let windows = on(Layout::Windows, &["fd00::/8", "a.example", "x/y", "x/y"]);
        assert_eq!(windows.entries, ["a.example"]);
        assert_eq!(windows.dropped, ["fd00::/8", "x/y"]);
        for layout in [Layout::Gnome, Layout::Kde] {
            let desktop = on(layout, &["*ads*", "a.example", "fd00::/8"]);
            assert_eq!(desktop.entries, ["a.example", "fd00::/8"]);
            assert_eq!(desktop.dropped, ["*ads*"]);
        }
    }

    /// Windows refuses the whole list, and with it the proxy, over any one of these.
    #[test]
    fn nothing_that_windows_refuses_gets_through() {
        let list = ["fd00::1", "a.example/", "::1/", " ", "", "10.0.0.0/8/"];
        for entry in on(Layout::Windows, &list).entries {
            assert!(!entry.ends_with('/'), "{entry}");
            assert!(!entry.contains(':') || entry.starts_with('['), "{entry}");
            assert!(!entry.trim().is_empty());
        }
    }

    #[test]
    fn spaces_doubles_and_separators_inside_an_entry_are_cleaned_up() {
        let messy = [" a.example ", "a.example/", "b.example;c.example", "", "  "];
        for layout in EVERY {
            assert_eq!(
                entries(layout, &messy),
                ["a.example", "b.example", "c.example"]
            );
        }
    }

    #[test]
    fn a_public_address_is_not_taken_for_a_network_at_home() {
        assert_eq!(wildcard_address("172.2*"), None);
        assert_eq!(wildcard_address("300.*"), None);
        assert_eq!(wildcard_address("*.10"), None);
        assert_eq!(wildcard_address("10.*.1.*"), None);
        assert_eq!(wildcard_address("*"), None);
        assert_eq!(on(Layout::Gnome, &["172.2*"]).dropped, ["172.2*"]);
    }
}
