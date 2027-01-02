use std::sync::Mutex;

use super::command::{self, ProxyCommand};
use super::{without_wininet_local, Hold, Point, Target, PROXY_HOST};

const NETWORKSETUP: &str = "/usr/sbin/networksetup";

/// One run of scutil answers all of it in a few milliseconds, where
/// networksetup takes a run for each network.
const ASK_CONFIGD: &str = r"printf 'list Setup:/Network/Service/[^/]+\nshow State:/Network/Global/IPv4\nshow State:/Network/Global/IPv6\nshow State:/Network/Global/Proxies\n' | /usr/sbin/scutil";

/// The networks there were at the last start. macOS keeps a proxy for each, so
/// one that comes later goes out directly.
static NETWORKS: Mutex<Vec<String>> = Mutex::new(Vec::new());

pub fn hold(point: &Point) -> Hold {
    let known = NETWORKS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    ask_configd().map_or(Hold::Unknown, |shown| read_hold(&shown, point, &known))
}

fn ask_configd() -> Option<String> {
    command::output(&ProxyCommand::new("/bin/sh", ["-c", ASK_CONFIGD]))
}

fn networks(shown: &str) -> Vec<String> {
    shown
        .lines()
        .filter_map(|line| line.trim().strip_prefix("subKey ["))
        .filter_map(|line| Some(line.split_once("] = ")?.1.to_owned()))
        .collect()
}

fn read_hold(shown: &str, point: &Point, known: &[String]) -> Hold {
    if networks(shown)
        .iter()
        .any(|network| !known.contains(network))
    {
        return Hold::Joined;
    }
    // Two spaces in: what is nested deeper belongs to one interface.
    let field = |name: &str| {
        shown
            .lines()
            .filter_map(|line| line.strip_prefix("  ")?.split_once(" : "))
            .find_map(|(key, value)| (key == name).then_some(value))
    };
    if field("PrimaryService").is_none() {
        return Hold::Unknown;
    }
    let port = point.port.to_string();
    let ours = ["HTTP", "HTTPS"].iter().all(|kind| {
        field(&format!("{kind}Enable")) == Some("1")
            && field(&format!("{kind}Proxy")) == Some(PROXY_HOST)
            && field(&format!("{kind}Port")) == Some(&port)
    });
    let script =
        field("ProxyAutoConfigURLString").filter(|_| field("ProxyAutoConfigEnable") == Some("1"));
    if ours && script == point.pac_url.as_deref() {
        Hold::Kept
    } else {
        Hold::Lost
    }
}

pub fn start(target: &Target) -> bool {
    *NETWORKS
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner()) = ask_configd()
        .map(|shown| networks(&shown))
        .unwrap_or_default();
    let commands: Vec<_> = network_services()
        .iter()
        .flat_map(|service| start_commands(service, target))
        .collect();
    command::run_all(commands, command::spawn)
}

pub fn stop() -> bool {
    let commands: Vec<_> = network_services()
        .iter()
        .flat_map(|service| stop_commands(service))
        .collect();
    command::run_all(commands, command::spawn)
}

fn network_services() -> Vec<String> {
    command::output(&networksetup(&["-listallnetworkservices"]))
        .map(|listed| parse_network_services(&listed))
        .unwrap_or_default()
}

fn parse_network_services(stdout: &str) -> Vec<String> {
    stdout
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .filter(|line| !line.starts_with('*'))
        .filter(|line| !line.starts_with("An asterisk "))
        .map(str::to_owned)
        .collect()
}

fn networksetup(args: &[&str]) -> ProxyCommand {
    ProxyCommand::new(NETWORKSETUP, args.iter().copied())
}

fn start_commands(service: &str, target: &Target) -> Vec<ProxyCommand> {
    match target {
        Target::Manual {
            port,
            bypass_domain,
        } => {
            let mut commands = manual_commands(service, *port, bypass_domain);
            // Last, or there is no proxy at all until the ones above are on.
            commands.push(networksetup(&["-setautoproxystate", service, "off"]));
            commands
        }
        Target::Pac {
            url,
            port,
            bypass_domain,
        } => {
            let mut commands = manual_commands(service, *port, bypass_domain);
            commands.push(networksetup(&["-setautoproxyurl", service, url]));
            commands.push(networksetup(&["-setautoproxystate", service, "on"]));
            commands
        }
    }
}

fn manual_commands(service: &str, port: u16, bypass_domain: &[String]) -> Vec<ProxyCommand> {
    let port = port.to_string();
    vec![
        networksetup(&["-setwebproxy", service, PROXY_HOST, &port]),
        networksetup(&["-setsecurewebproxy", service, PROXY_HOST, &port]),
        networksetup(&["-setsocksfirewallproxy", service, PROXY_HOST, &port]),
        bypass_command(service, bypass_domain),
        networksetup(&["-setwebproxystate", service, "on"]),
        networksetup(&["-setsecurewebproxystate", service, "on"]),
        networksetup(&["-setsocksfirewallproxystate", service, "on"]),
    ]
}

fn stop_commands(service: &str) -> Vec<ProxyCommand> {
    vec![
        networksetup(&["-setautoproxystate", service, "off"]),
        networksetup(&["-setwebproxystate", service, "off"]),
        networksetup(&["-setsecurewebproxystate", service, "off"]),
        networksetup(&["-setsocksfirewallproxystate", service, "off"]),
        bypass_command(service, &[]),
    ]
}

fn bypass_command(service: &str, bypass_domain: &[String]) -> ProxyCommand {
    let mut args = vec!["-setproxybypassdomains", service];
    let domains = without_wininet_local(bypass_domain);
    if domains.is_empty() {
        args.push("Empty");
    } else {
        args.extend(domains);
    }
    networksetup(&args)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(proxies: &str) -> String {
        format!(
            "  subKey [0] = Setup:/Network/Service/A\n\
             \x20 subKey [1] = Setup:/Network/Service/B\n\
             <dictionary> {{\n  PrimaryInterface : en0\n  PrimaryService : A\n}}\n\
             \x20 No such key\n<dictionary> {{\n{proxies}  FTPPassive : 1\n}}\n"
        )
    }

    fn point(pac_url: Option<&str>) -> Point {
        Point {
            port: 7890,
            pac_url: pac_url.map(str::to_owned),
        }
    }

    const BOTH: [&str; 2] = ["Setup:/Network/Service/A", "Setup:/Network/Service/B"];
    const OURS: &str = "  HTTPEnable : 1\n  HTTPPort : 7890\n  HTTPProxy : 127.0.0.1\n  HTTPSEnable : 1\n  HTTPSPort : 7890\n  HTTPSProxy : 127.0.0.1\n";

    fn hold_of(shown: &str, point: &Point) -> Hold {
        read_hold(shown, point, &BOTH.map(str::to_owned))
    }

    #[test]
    fn tells_a_proxy_that_stands_from_one_taken_away() {
        let direct = point(None);
        assert_eq!(hold_of(&shown(OURS), &direct), Hold::Kept);
        assert_eq!(hold_of(&shown(""), &direct), Hold::Lost);
        for (from, to) in [
            ("HTTPSEnable : 1", "HTTPSEnable : 0"),
            ("HTTPPort : 7890", "HTTPPort : 7897"),
            ("HTTPProxy : 127.0.0.1", "HTTPProxy : 10.0.0.1"),
        ] {
            assert_eq!(
                hold_of(&shown(&OURS.replace(from, to)), &direct),
                Hold::Lost
            );
        }
        let nested = OURS.replace("  ", "    ");
        let scoped = format!("  __SCOPED__ : <dictionary> {{\n{nested}  }}\n");
        assert_eq!(hold_of(&shown(&scoped), &direct), Hold::Lost);
    }

    #[test]
    fn holds_a_script_only_to_the_url_it_was_set_to() {
        let url = "http://127.0.0.1:5/flclash.pac?v=0";
        let scripted =
            format!("{OURS}  ProxyAutoConfigEnable : 1\n  ProxyAutoConfigURLString : {url}\n");
        assert_eq!(hold_of(&shown(&scripted), &point(Some(url))), Hold::Kept);
        assert_eq!(hold_of(&shown(&scripted), &point(None)), Hold::Lost);
        assert_eq!(hold_of(&shown(OURS), &point(Some(url))), Hold::Lost);
        let off = scripted.replace("ConfigEnable : 1", "ConfigEnable : 0");
        assert_eq!(hold_of(&shown(&off), &point(None)), Hold::Kept);
    }

    #[test]
    fn sees_a_network_that_came_after_the_start() {
        let known = [BOTH[0].to_owned()];
        assert_eq!(read_hold(&shown(OURS), &point(None), &known), Hold::Joined);
    }

    #[test]
    fn says_nothing_about_a_computer_that_is_offline() {
        let offline = shown("").replace("  PrimaryService : A\n", "");
        assert_eq!(hold_of(&offline, &point(None)), Hold::Unknown);
    }

    #[test]
    fn filters_the_service_list_header_disabled_services_and_blanks() {
        let services = parse_network_services(
            "An asterisk (*) denotes that a network service is disabled.\n\
             Wi-Fi\n\
             *Thunderbolt Bridge\n\
             USB 10/100/1000 LAN\n\n",
        );
        assert_eq!(services, ["Wi-Fi", "USB 10/100/1000 LAN"]);
    }

    #[test]
    fn passes_bypass_domains_as_separate_arguments() {
        let command = bypass_command("Wi-Fi", &["localhost".into(), "*.lan".into()]);
        assert_eq!(
            command.args,
            ["-setproxybypassdomains", "Wi-Fi", "localhost", "*.lan"]
        );
    }

    #[test]
    fn leaves_out_the_wininet_local_entry() {
        let command = bypass_command("Wi-Fi", &["<local>".into(), "*.lan".into()]);
        assert_eq!(command.args, ["-setproxybypassdomains", "Wi-Fi", "*.lan"]);
        assert_eq!(
            bypass_command("Wi-Fi", &["<local>".into()]).args,
            ["-setproxybypassdomains", "Wi-Fi", "Empty"]
        );
    }

    #[test]
    fn uses_empty_when_clearing_bypass_domains() {
        assert_eq!(
            bypass_command("Wi-Fi", &[]).args,
            ["-setproxybypassdomains", "Wi-Fi", "Empty"]
        );
    }

    #[test]
    fn configures_values_before_enabling_proxy_states() {
        let flags: Vec<_> = manual_commands("Wi-Fi", 7890, &[])
            .into_iter()
            .map(|command| command.args[0].clone())
            .collect();
        assert_eq!(
            flags,
            [
                "-setwebproxy",
                "-setsecurewebproxy",
                "-setsocksfirewallproxy",
                "-setproxybypassdomains",
                "-setwebproxystate",
                "-setsecurewebproxystate",
                "-setsocksfirewallproxystate",
            ]
        );
    }

    /// Turned off first, it would leave every program direct meanwhile.
    #[test]
    fn never_has_every_proxy_off_while_changing_between_the_two() {
        let manual = manual_commands("Wi-Fi", 7890, &[]);
        let args = |target: &Target| -> Vec<Vec<String>> {
            start_commands("Wi-Fi", target)
                .into_iter()
                .map(|command| command.args)
                .collect()
        };
        let pac = args(&Target::Pac {
            url: "http://127.0.0.1:5/flclash.pac?v=0".into(),
            port: 7890,
            bypass_domain: &[],
        });
        let (first, last) = pac.split_at(manual.len());
        assert!(first.iter().eq(manual.iter().map(|command| &command.args)));
        assert_eq!(
            last,
            [
                vec![
                    "-setautoproxyurl",
                    "Wi-Fi",
                    "http://127.0.0.1:5/flclash.pac?v=0"
                ],
                vec!["-setautoproxystate", "Wi-Fi", "on"],
            ]
        );
        let port = args(&Target::Manual {
            port: 7890,
            bypass_domain: &[],
        });
        let (first, last) = port.split_at(manual.len());
        assert!(first.iter().eq(manual.iter().map(|command| &command.args)));
        assert_eq!(last, [["-setautoproxystate", "Wi-Fi", "off"]]);
    }
}
