//! How each system cuts its proxy settings into pieces, and what goes into them. All of
//! it is known everywhere, so every system is tested on every system.

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::bypass;
use super::system::Settings;

const HERE: &str = "127.0.0.1";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum Layout {
    Mac,
    Windows,
    /// Also MATE, which has the same under another name.
    Gnome,
    Kde,
}

/// The names of the pieces. On GNOME and KDE they are the names of the system.
pub mod piece {
    pub const WEB: &str = "web";
    pub const SECURE: &str = "secure";
    pub const SOCKS: &str = "socks";
    pub const PROXY: &str = "proxy";
    pub const SCRIPT: &str = "script";
    pub const DISCOVERY: &str = "discovery";
    pub const BYPASS: &str = "bypass";

    pub const GNOME_MODE: &str = "mode";
    pub const GNOME_BYPASS: &str = "ignore-hosts";
    pub const GNOME_SCRIPT: &str = "autoconfig-url";
    pub const GNOME_PROXIES: [&str; 3] = ["http", "https", "socks"];

    pub const KDE_MODE: &str = "ProxyType";
    pub const KDE_BYPASS: &str = "NoProxyFor";
    pub const KDE_SCRIPT: &str = "Proxy Config Script";
    /// Turns the list around: only what is on it goes through the proxy.
    pub const KDE_REVERSED: &str = "ReversedException";
    pub const KDE_PROXIES: [&str; 3] = ["httpProxy", "httpsProxy", "socksProxy"];
    pub const KDE: [&str; 7] = [
        KDE_PROXIES[0],
        KDE_PROXIES[1],
        KDE_PROXIES[2],
        KDE_BYPASS,
        KDE_SCRIPT,
        KDE_REVERSED,
        KDE_MODE,
    ];
}

use piece::*;

/// Something on this computer that settings lead to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum End {
    Proxy(u16),
    /// The script that Myntra used to serve.
    Script(u16),
}

#[derive(Debug, PartialEq, Eq)]
pub struct Ours {
    pub settings: Settings,
    pub dropped: Vec<String>,
}

impl Layout {
    /// What the place holds while Myntra has it. An address that is switched off is left
    /// where it is, so there is less to put back.
    pub fn ours(self, now: &Settings, port: u16, list: &[String]) -> Ours {
        let bypass::Translated { entries, dropped } = bypass::translate(self, list);
        let mut settings = now.clone();
        let mut set = |name: &str, value: Value| {
            settings.insert(name.to_owned(), value);
        };
        match self {
            Self::Mac => {
                for name in [WEB, SECURE, SOCKS] {
                    set(name, json!({"on": true, "host": HERE, "port": port}));
                }
                set(SCRIPT, script(false, text(&at(now, SCRIPT)["url"])));
                set(DISCOVERY, json!(false));
                set(BYPASS, json!(entries));
            }
            Self::Windows => {
                set(
                    PROXY,
                    json!({"on": true, "server": format!("{HERE}:{port}")}),
                );
                set(SCRIPT, script(false, text(&at(now, SCRIPT)["url"])));
                set(DISCOVERY, json!(false));
                set(BYPASS, json!(entries.join(";")));
            }
            Self::Gnome => {
                for name in GNOME_PROXIES {
                    set(name, json!({"host": HERE, "port": port}));
                }
                set(GNOME_BYPASS, json!(entries));
                set(GNOME_MODE, json!("manual"));
            }
            Self::Kde => {
                for name in KDE_PROXIES {
                    let scheme = if name == "socksProxy" {
                        "socks"
                    } else {
                        "http"
                    };
                    set(name, json!(format!("{scheme}://{HERE}:{port}")));
                }
                set(KDE_BYPASS, json!(entries.join(",")));
                if is_yes(at(now, KDE_REVERSED)) {
                    set(KDE_REVERSED, json!("false"));
                }
                set(KDE_MODE, json!("1"));
            }
        }
        Ours { settings, dropped }
    }

    /// The pieces that lead to something on this computer, and are switched on.
    pub fn ends(self, now: &Settings) -> Vec<(&'static str, End)> {
        let old_script = |name: &'static str, url: &Value| {
            script_port(text(url)).map(|port| (name, End::Script(port)))
        };
        let mut ends = Vec::new();
        match self {
            Self::Mac => {
                for name in [WEB, SECURE, SOCKS] {
                    let proxy = at(now, name);
                    if is_on(proxy) && text(&proxy["host"]) == HERE {
                        ends.extend(number(&proxy["port"]).map(|port| (name, End::Proxy(port))));
                    }
                }
                if is_on(at(now, SCRIPT)) {
                    ends.extend(old_script(SCRIPT, &at(now, SCRIPT)["url"]));
                }
            }
            Self::Windows => {
                if is_on(at(now, PROXY)) {
                    let port = port_here(text(&at(now, PROXY)["server"]));
                    ends.extend(port.map(|port| (PROXY, End::Proxy(port))));
                }
                if is_on(at(now, SCRIPT)) {
                    ends.extend(old_script(SCRIPT, &at(now, SCRIPT)["url"]));
                }
            }
            Self::Gnome => match text(at(now, GNOME_MODE)) {
                "manual" => {
                    for name in GNOME_PROXIES {
                        let proxy = at(now, name);
                        if text(&proxy["host"]) == HERE {
                            let port = number(&proxy["port"]);
                            ends.extend(port.map(|port| (name, End::Proxy(port))));
                        }
                    }
                }
                "auto" => ends.extend(old_script(GNOME_SCRIPT, at(now, GNOME_SCRIPT))),
                _ => {}
            },
            Self::Kde => match text(at(now, KDE_MODE)) {
                "1" => {
                    for name in KDE_PROXIES {
                        let server = text(at(now, name)).split_once("://");
                        let port = server.and_then(|(_, server)| port_here(server));
                        ends.extend(port.map(|port| (name, End::Proxy(port))));
                    }
                }
                "2" => ends.extend(old_script(KDE_SCRIPT, at(now, KDE_SCRIPT))),
                _ => {}
            },
        }
        ends
    }

    /// With these pieces switched off and emptied, and everything else as it is.
    pub fn without(self, now: &Settings, names: &[&str]) -> Settings {
        let mut then = now.clone();
        for &name in names {
            let empty = match self {
                Self::Mac if name != SCRIPT => json!({"on": false, "host": "", "port": 0}),
                Self::Windows if name != SCRIPT => json!({"on": false, "server": ""}),
                Self::Mac | Self::Windows => script(false, ""),
                Self::Gnome if name != GNOME_SCRIPT => json!({"host": null, "port": null}),
                Self::Gnome | Self::Kde => Value::Null,
            };
            then.insert(name.to_owned(), empty);
        }
        if let Some((mode, proxies)) = self.mode()
            && !names.is_empty()
            && !proxies.iter().any(|&name| self.has_proxy(at(&then, name)))
        {
            then.insert(mode.to_owned(), Value::Null);
        }
        then
    }

    /// Where one switch turns on several pieces at once.
    pub fn mode(self) -> Option<(&'static str, [&'static str; 3])> {
        match self {
            Self::Mac | Self::Windows => None,
            Self::Gnome => Some((GNOME_MODE, GNOME_PROXIES)),
            Self::Kde => Some((KDE_MODE, KDE_PROXIES)),
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Mac => "a network service",
            Self::Windows => "a connection",
            Self::Gnome => "GNOME",
            Self::Kde => "KDE",
        }
    }

    fn has_proxy(self, value: &Value) -> bool {
        let address = if self == Self::Gnome {
            &value["host"]
        } else {
            value
        };
        !text(address).is_empty()
    }
}

/// What may be left by somebody who was ended in the middle of going back. On a Mac an
/// address is on as soon as it is written, and is switched off after that.
pub fn halfway_back(layout: Layout, before: &Settings) -> Settings {
    let mut settings = Settings::new();
    if layout == Layout::Mac {
        for (name, value) in before {
            if value["on"] == json!(false) {
                let mut on = value.clone();
                on["on"] = json!(true);
                settings.insert(name.clone(), on);
            }
        }
    }
    settings
}

/// Goes back piece by piece: what is still ours becomes what it was, and what somebody
/// has changed since stays.
pub fn put_back(layout: Layout, now: &Settings, ours: &[Settings], before: &Settings) -> Back {
    let is_ours = |name: &str| ours.iter().any(|ours| ours.get(name) == now.get(name));
    let is_foreign = |name: &str| !is_ours(name) && now.get(name) != before.get(name);
    let mut then = now.clone();
    for (name, value) in before {
        if is_ours(name) {
            then.insert(name.clone(), value.clone());
        }
    }
    // Somebody's own proxy would be switched off along with ours.
    if let Some((mode, proxies)) = layout.mode()
        && proxies.iter().any(|name| is_foreign(name))
        && let Some(value) = now.get(mode)
    {
        then.insert(mode.to_owned(), value.clone());
    }
    Back {
        is_changed: now.keys().any(|name| is_foreign(name)),
        then,
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Back {
    pub then: Settings,
    /// Some of it was no longer ours.
    pub is_changed: bool,
}

/// The pieces of `now` that are still as they were, filled with ours.
pub fn fill_in(now: &Settings, before: &Settings, ours: &Settings) -> Settings {
    now.iter()
        .map(|(name, value)| {
            let from = if before.get(name) == Some(value) {
                ours.get(name).unwrap_or(value)
            } else {
                value
            };
            (name.clone(), from.clone())
        })
        .collect()
}

/// What was there before us, when some of it may already be ours.
pub fn before_ours(now: &Settings, ours: &[Settings], before: &Settings) -> Settings {
    now.iter()
        .map(|(name, value)| {
            let is_ours = ours.iter().any(|ours| ours.get(name) == Some(value));
            let from = before.get(name).filter(|_| is_ours).unwrap_or(value);
            (name.clone(), from.clone())
        })
        .collect()
}

/// Null for a piece that is not there, as in a record from another version.
fn at<'a>(settings: &'a Settings, name: &str) -> &'a Value {
    static NOTHING: Value = Value::Null;
    settings.get(name).unwrap_or(&NOTHING)
}

/// As KDE reads it.
fn is_yes(value: &Value) -> bool {
    ["true", "on", "yes", "1"]
        .iter()
        .any(|yes| text(value).eq_ignore_ascii_case(yes))
}

fn script(on: bool, url: &str) -> Value {
    json!({"on": on, "url": url})
}

fn is_on(value: &Value) -> bool {
    value["on"] == json!(true)
}

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

fn number(value: &Value) -> Option<u16> {
    value.as_u64()?.try_into().ok()
}

fn port_here(server: &str) -> Option<u16> {
    let port = server.strip_prefix(HERE)?;
    // KDE writes a space there itself.
    port.strip_prefix([':', ' '])?.parse().ok()
}

/// `http://127.0.0.1:<port>/flclash.pac`, also with `?v=` and a number.
fn script_port(url: &str) -> Option<u16> {
    let (server, path) = url.strip_prefix("http://")?.split_once('/')?;
    let rest = path.strip_prefix("flclash.pac")?;
    let is_plain = match rest.strip_prefix("?v=") {
        Some(version) => !version.is_empty() && version.bytes().all(|digit| digit.is_ascii_digit()),
        None => rest.is_empty(),
    };
    port_here(server).filter(|_| is_plain)
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    pub const EVERY: [Layout; 4] = [Layout::Mac, Layout::Windows, Layout::Gnome, Layout::Kde];

    fn settings(pieces: Value) -> Settings {
        serde_json::from_value(pieces).unwrap()
    }

    /// As on a computer where nobody has ever set a proxy.
    pub fn untouched(layout: Layout) -> Settings {
        settings(match layout {
            Layout::Mac => json!({
                "web": {"on": false, "host": "", "port": 0},
                "secure": {"on": false, "host": "", "port": 0},
                "socks": {"on": false, "host": "", "port": 0},
                "script": {"on": false, "url": ""},
                "discovery": false,
                "bypass": ["*.local", "169.254/16"],
            }),
            Layout::Windows => json!({
                "proxy": {"on": false, "server": ""},
                "script": {"on": false, "url": ""},
                "discovery": true,
                "bypass": "",
            }),
            Layout::Gnome => json!({
                "http": {"host": null, "port": null},
                "https": {"host": null, "port": null},
                "socks": {"host": null, "port": null},
                "ignore-hosts": null,
                "autoconfig-url": null,
                "mode": null,
            }),
            Layout::Kde => KDE.iter().map(|&name| (name, Value::Null)).collect(),
        })
    }

    /// The user's own proxy and list, own script, and automatic discovery.
    pub fn of_the_user(layout: Layout) -> [Settings; 3] {
        let with = |pieces: Value| {
            let mut all = untouched(layout);
            all.extend(settings(pieces));
            all
        };
        match layout {
            Layout::Mac => [
                with(json!({
                    "web": {"on": true, "host": "proxy.example", "port": 8080},
                    "secure": {"on": true, "host": "proxy.example", "port": 8443},
                    "bypass": ["intra.example"],
                })),
                with(json!({"script": {"on": true, "url": "http://w.example/p.pac"}})),
                with(json!({"discovery": true})),
            ],
            Layout::Windows => [
                with(json!({
                    "proxy": {"on": true, "server": "http=proxy.example:8080"},
                    "bypass": "*.intra.example;<local>",
                    "discovery": false,
                })),
                with(json!({"script": {"on": true, "url": "http://w.example/p.pac"}})),
                with(json!({"discovery": true})),
            ],
            Layout::Gnome => [
                with(json!({
                    "http": {"host": "proxy.example", "port": 8080},
                    "ignore-hosts": ["intra.example"],
                    "mode": "manual",
                })),
                with(json!({"autoconfig-url": "http://w.example/p.pac", "mode": "auto"})),
                with(json!({"mode": "auto"})),
            ],
            Layout::Kde => [
                with(json!({
                    "httpProxy": "http://proxy.example 8080",
                    "NoProxyFor": "intra.example",
                    "ReversedException": "true",
                    "ProxyType": "1",
                })),
                with(json!({"Proxy Config Script": "http://w.example/p.pac", "ProxyType": "2"})),
                with(json!({"ProxyType": "3"})),
            ],
        }
    }

    fn list() -> Vec<String> {
        vec!["localhost".to_owned(), "10.*".to_owned()]
    }

    /// Something in between, as when the user opens the settings of the system.
    fn change(now: &mut Settings, pieces: Value) {
        now.extend(settings(pieces));
    }

    #[test]
    fn taking_over_and_going_back_ends_where_it_began() {
        for layout in EVERY {
            for before in of_the_user(layout).into_iter().chain([untouched(layout)]) {
                let ours = layout.ours(&before, 7890, &list()).settings;
                assert_ne!(ours, before);
                let keys: Vec<_> = ours.keys().collect();
                assert_eq!(keys, before.keys().collect::<Vec<_>>(), "{layout:?}");
                let back = put_back(layout, &ours, std::slice::from_ref(&ours), &before);
                assert_eq!(back.then, before, "{layout:?}");
                assert!(!back.is_changed);
            }
        }
    }

    #[test]
    fn nothing_else_of_the_system_sends_programs_around_ours() {
        for layout in EVERY {
            for before in of_the_user(layout) {
                let ours = layout.ours(&before, 7890, &list()).settings;
                let ends = layout.ends(&ours);
                let only = [End::Proxy(7890)];
                assert!(ends.iter().all(|(_, end)| only.contains(end)));
                assert_eq!(ends.len(), if layout == Layout::Windows { 1 } else { 3 });
                match layout {
                    Layout::Mac | Layout::Windows => {
                        assert_eq!(ours[SCRIPT]["on"], false);
                        assert_eq!(ours[DISCOVERY], false);
                    }
                    Layout::Gnome => assert_eq!(ours[GNOME_MODE], "manual"),
                    Layout::Kde => {
                        assert_eq!(ours[KDE_MODE], "1");
                        assert_ne!(ours[KDE_REVERSED], "true");
                    }
                }
            }
        }
    }

    #[test]
    fn what_somebody_set_in_the_meantime_stays() {
        for layout in EVERY {
            let before = untouched(layout);
            let ours = layout.ours(&before, 7890, &list()).settings;
            let own = of_the_user(layout)[0].clone();
            let mut now = ours.clone();
            let name = match layout {
                Layout::Mac => WEB,
                Layout::Windows => PROXY,
                Layout::Gnome => GNOME_PROXIES[0],
                Layout::Kde => KDE_PROXIES[0],
            };
            change(&mut now, json!({name: own[name]}));
            let back = put_back(layout, &now, &[ours], &before);
            assert!(back.is_changed);
            assert_eq!(back.then[name], own[name], "{layout:?}");
            assert!(layout.ends(&back.then).is_empty(), "{layout:?}");
            if let Some((mode, _)) = layout.mode() {
                assert_eq!(back.then[mode], own[mode], "{layout:?}");
            }
        }
    }

    #[test]
    fn only_the_list_was_changed_so_the_proxy_still_goes() {
        let before = untouched(Layout::Gnome);
        let ours = Layout::Gnome.ours(&before, 7890, &list()).settings;
        let mut now = ours.clone();
        change(&mut now, json!({"ignore-hosts": ["mine.example"]}));
        let back = put_back(Layout::Gnome, &now, &[ours], &before);
        assert_eq!(back.then[GNOME_MODE], Value::Null);
        assert_eq!(back.then[GNOME_BYPASS], json!(["mine.example"]));
    }

    #[test]
    fn what_the_last_port_left_is_ours_too() {
        for layout in EVERY {
            let before = untouched(layout);
            let old = layout.ours(&before, 7890, &list()).settings;
            let new = layout.ours(&old, 7891, &list()).settings;
            let mut half = new.clone();
            let name = layout.ends(&new)[0].0;
            change(&mut half, json!({name: old[name]}));
            let ours = [old, new];
            assert_eq!(before_ours(&half, &ours, &before), before);
            assert_eq!(put_back(layout, &half, &ours, &before).then, before);
        }
    }

    #[test]
    fn filling_in_only_touches_what_nobody_else_has() {
        for layout in EVERY {
            let before = untouched(layout);
            let ours = layout.ours(&before, 7890, &list()).settings;
            assert_eq!(fill_in(&before, &before, &ours), ours);
            let mut now = before.clone();
            let name = layout.ends(&ours)[0].0;
            let own = &of_the_user(layout)[0][name];
            change(&mut now, json!({name: own}));
            assert_eq!(&fill_in(&now, &before, &ours)[name], own);
        }
    }

    #[test]
    fn a_leftover_of_an_older_version_is_recognised() {
        for url in [
            "http://127.0.0.1:53211/flclash.pac",
            "http://127.0.0.1:53211/flclash.pac?v=17",
        ] {
            assert_eq!(script_port(url), Some(53211));
        }
        for url in [
            "http://127.0.0.1:53211/flclash.pac?v=",
            "http://127.0.0.1:53211/flclash.pac?v=1x",
            "http://127.0.0.1:53211/flclash.pac2",
            "http://127.0.0.1/flclash.pac",
            "http://192.0.2.1:53211/flclash.pac",
            "https://127.0.0.1:53211/flclash.pac",
            "http://127.0.0.1:53211/proxy.pac",
        ] {
            assert_eq!(script_port(url), None, "{url}");
        }
        assert_eq!(port_here("127.0.0.1:7890"), Some(7890));
        assert_eq!(port_here("127.0.0.1 7890"), Some(7890));
        assert_eq!(port_here("127.0.0.10:7890"), None);
        assert_eq!(port_here("127.0.0.1:78900"), None);
    }

    #[test]
    fn only_what_is_left_over_goes() {
        let web = settings(json!({
            "web": {"on": true, "host": "127.0.0.1", "port": 7890},
            "secure": {"on": true, "host": "proxy.example", "port": 8443},
            "script": {"on": true, "url": "http://127.0.0.1:5000/flclash.pac"},
        }));
        let mut mac = untouched(Layout::Mac);
        mac.extend(web);
        let ends = Layout::Mac.ends(&mac);
        assert_eq!(ends, [(WEB, End::Proxy(7890)), (SCRIPT, End::Script(5000))]);
        let then = Layout::Mac.without(&mac, &[WEB, SCRIPT]);
        assert_eq!(then[WEB], untouched(Layout::Mac)[WEB]);
        assert_eq!(then[SCRIPT], untouched(Layout::Mac)[SCRIPT]);
        assert_eq!(then[SECURE], mac[SECURE]);

        for layout in [Layout::Gnome, Layout::Kde] {
            let (mode, proxies) = layout.mode().unwrap();
            let mut now = layout.ours(&untouched(layout), 7890, &[]).settings;
            let all = layout.without(&now, &proxies);
            assert_eq!(all[mode], Value::Null);
            change(
                &mut now,
                json!({proxies[2]: of_the_user(layout)[0][proxies[0]]}),
            );
            let some = layout.without(&now, &proxies[..2]);
            assert_eq!(some[mode], now[mode]);
            assert_eq!(layout.without(&now, &[]), now);
        }
    }

    #[test]
    fn a_proxy_that_is_switched_off_is_not_a_leftover() {
        for layout in EVERY {
            let mut now = layout.ours(&untouched(layout), 7890, &[]).settings;
            match layout {
                Layout::Mac => {
                    for name in [WEB, SECURE, SOCKS] {
                        now.get_mut(name).unwrap()["on"] = json!(false);
                    }
                }
                Layout::Windows => now.get_mut(PROXY).unwrap()["on"] = json!(false),
                Layout::Gnome | Layout::Kde => {
                    now.insert(layout.mode().unwrap().0.to_owned(), Value::Null);
                }
            }
            assert!(layout.ends(&now).is_empty(), "{layout:?}");
        }
    }
}
