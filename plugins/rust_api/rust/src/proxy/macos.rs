use super::command::{self, ProxyCommand};
use super::{without_wininet_local, Target, PROXY_HOST};

const NETWORKSETUP: &str = "/usr/sbin/networksetup";

pub fn start(target: &Target) -> bool {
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
