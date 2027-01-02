//! Gives the computer another way out while the stage runs, and expects to hear of it
//! over the bridge. What counts as a change is checked by `live_network`.

use std::process::Command;
use std::thread::sleep;
use std::time::{Duration, Instant};

use serde_json::Value;

use crate::Check;
use crate::stage::Stage;

pub const CHECKS: &[Check] = &[
    ("another way out is told once", told_once),
    ("our own card is not told", own_card),
];

const SILENCE: Duration = Duration::from_secs(2);

/// Cards that lead nowhere. The system prefers them for as long as they are there.
#[cfg(target_os = "linux")]
const CARD: &str = "probe0";
#[cfg(target_os = "linux")]
const PREPARE: &str = "sudo ip link add probe0 type dummy
    sudo ip address add 10.78.0.2/24 dev probe0
    sudo ip link set probe0 up";
#[cfg(target_os = "linux")]
const ARRIVE: &str = "sudo ip route add default via 10.78.0.1 dev probe0 metric 1";
#[cfg(target_os = "linux")]
const LEAVE: &str = "sudo ip route del default via 10.78.0.1 dev probe0 metric 1";
#[cfg(target_os = "linux")]
const CLEAN: &str = "sudo ip link del probe0";

#[cfg(target_os = "macos")]
const CARD: &str = "feth8";
#[cfg(target_os = "macos")]
const PREPARE: &str = "sudo ifconfig feth8 create
    sudo ifconfig feth9 create
    sudo ifconfig feth8 peer feth9
    sudo ifconfig feth9 up
    sudo ifconfig feth8 10.78.0.2/24 up";
#[cfg(target_os = "macos")]
const ARRIVE: &str = "sudo scutil <<'END'
d.init
d.add Addresses * 10.78.0.2
d.add InterfaceName feth8
d.add Router 10.78.0.1
d.add OverridePrimary # 1
set State:/Network/Service/probe/IPv4
END";
#[cfg(target_os = "macos")]
const LEAVE: &str = "echo remove State:/Network/Service/probe/IPv4 | sudo scutil";
#[cfg(target_os = "macos")]
const CLEAN: &str = "sudo ifconfig feth8 destroy
    sudo ifconfig feth9 destroy";

#[cfg(windows)]
const CARD: &str = "probe";
#[cfg(windows)]
const PREPARE: &str = "New-VMSwitch -Name probe -SwitchType Internal | Out-Null
    Rename-NetAdapter 'vEthernet (probe)' probe
    Set-NetIPInterface -InterfaceAlias probe -InterfaceMetric 1 -Dhcp Disabled
    New-NetIPAddress -InterfaceAlias probe -IPAddress 10.78.0.2 -PrefixLength 24 | Out-Null
    Start-Sleep 4";
#[cfg(windows)]
const ARRIVE: &str = "New-NetRoute -InterfaceAlias probe -DestinationPrefix 0.0.0.0/0 `
    -NextHop 10.78.0.1 -RouteMetric 0 -PolicyStore ActiveStore | Out-Null";
#[cfg(windows)]
const LEAVE: &str = "Remove-NetRoute -InterfaceAlias probe -DestinationPrefix 0.0.0.0/0 `
    -Confirm:$false";
#[cfg(windows)]
const CLEAN: &str = "Remove-VMSwitch probe -Force";

fn run(script: &str) {
    #[cfg(unix)]
    let status = Command::new("sh").args(["-ec", script]).status();
    #[cfg(windows)]
    let status = Command::new("pwsh")
        .args(["-NoProfile", "-NonInteractive", "-Command"])
        .arg(format!("$ErrorActionPreference = 'Stop'\n{script}"))
        .status();
    assert!(status.expect("the tool starts").success(), "{script}");
}

/// The card is there for as long as this is.
struct Card;

impl Card {
    fn new() -> Self {
        run(PREPARE);
        sleep(SILENCE);
        Self
    }
}

impl Drop for Card {
    fn drop(&mut self) {
        run(CLEAN);
    }
}

fn told_once() {
    let _card = Card::new();
    let mut stage = Stage::open(&[]);
    stage.ask("network.watch").expect("the network");
    let mut last = stage.event("network.moment", SILENCE);
    assert_eq!(last["phase"], "baseline");
    assert_eq!(last["online"], true);
    for (name, act) in [("another way out", ARRIVE), ("and back", LEAVE)] {
        let began = Instant::now();
        run(act);
        for phase in ["changed", "settled"] {
            let moment = stage.event("network.moment", SILENCE);
            println!("  {name}: {moment}, {:?} after the order", began.elapsed());
            assert_eq!(moment["phase"], phase);
            assert!(causes(&moment).contains(&"route"), "{moment}");
            assert_eq!(moment["online"], true);
            assert_eq!(
                moment["sequence"].as_u64(),
                last["sequence"].as_u64().map(|last| last + 1)
            );
            last = moment;
        }
        sleep(SILENCE);
        let now = stage.ask("network.first").expect("how it is");
        assert_eq!(now["phase"], "baseline");
        assert_eq!(now["sequence"], last["sequence"], "{now}");
    }
}

fn own_card() {
    let _card = Card::new();
    let mut stage = Stage::open(&[]);
    stage
        .ask(&format!(r#"network.own {{"name":"{CARD}"}}"#))
        .expect("the name");
    stage.ask("network.watch").expect("the network");
    let baseline = stage.event("network.moment", SILENCE);
    assert_eq!(baseline["phase"], "baseline");
    for act in [ARRIVE, LEAVE] {
        run(act);
        sleep(SILENCE);
        let now = stage.ask("network.first").expect("how it is");
        assert_eq!(now["sequence"], baseline["sequence"], "{now}");
    }
}

fn causes(moment: &Value) -> Vec<&str> {
    let causes = moment["causes"].as_array().expect("a list");
    causes.iter().filter_map(Value::as_str).collect()
}
