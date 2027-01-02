//! The whole of it on a computer that is not there, where a second takes no time.

use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use tokio::time::{Instant, sleep};

use super::scene::{Address, Card, Route, Scene};
use super::watch::{Bell, System, run};
use crate::api::network::NetworkCause::{
    self, Address as Addresses, Dns, Link, OtherVpn, Route as Routes, WatchRestarted, Woke,
};
use crate::api::network::NetworkMoment;
use crate::api::network::NetworkPhase::{self, Baseline, Changed, Settled};
use crate::base::{Failure, FailureKind};

/// What the interface was told, and how long after the start.
type Told = (Duration, NetworkMoment);

#[derive(Clone)]
struct Computer {
    script: Arc<Mutex<Script>>,
    told: Arc<Mutex<Vec<Told>>>,
    bell: Bell,
    start: Instant,
}

#[derive(Default)]
struct Script {
    scene: Scene,
    looks: usize,
    listens: Vec<Duration>,
    /// The next times that it can neither listen nor look.
    deaf: usize,
    blind: usize,
}

struct Ears;

impl System for Computer {
    type Ears = Ears;

    async fn listen(&self, _: &Bell) -> Result<Ears, Failure> {
        let at = self.start.elapsed();
        let mut script = self.script();
        script.listens.push(at);
        if script.deaf > 0 {
            script.deaf -= 1;
            return Err(Failure::new(FailureKind::Other, "network.deaf"));
        }
        Ok(Ears)
    }

    async fn look(&self) -> Result<Scene, Failure> {
        let mut script = self.script();
        script.looks += 1;
        if script.blind > 0 {
            script.blind -= 1;
            return Err(Failure::new(FailureKind::Other, "network.blind"));
        }
        Ok(script.scene.clone())
    }
}

impl Computer {
    /// Connected by cable, and looked at for the first time.
    async fn start() -> Self {
        let computer = Self::before(at_home());
        computer.run();
        computer.settle().await;
        assert_eq!(computer.phases(), [Baseline]);
        computer.forget();
        computer
    }

    fn before(scene: Scene) -> Self {
        Self {
            script: Arc::new(Mutex::new(Script {
                scene,
                ..Script::default()
            })),
            told: Arc::default(),
            bell: Bell::default(),
            start: Instant::now(),
        }
    }

    fn run(&self) {
        let told = self.told.clone();
        let start = self.start;
        let tell = move |moment| told.lock().unwrap().push((start.elapsed(), moment));
        tokio::spawn(run(self.clone(), self.bell.clone(), tell));
    }

    fn script(&self) -> MutexGuard<'_, Script> {
        self.script.lock().unwrap()
    }

    fn change(&self, change: impl FnOnce(&mut Scene)) {
        change(&mut self.script().scene);
        self.bell.ring();
    }

    async fn settle(&self) {
        sleep(Duration::from_secs(5)).await;
    }

    fn forget(&self) {
        self.told.lock().unwrap().clear();
    }

    fn told(&self) -> Vec<Told> {
        self.told.lock().unwrap().clone()
    }

    fn phases(&self) -> Vec<NetworkPhase> {
        self.told().iter().map(|(_, moment)| moment.phase).collect()
    }

    /// The one change that was told, with the causes that it had in the end.
    fn change_told(&self) -> (Vec<NetworkCause>, NetworkMoment) {
        assert_eq!(self.phases(), [Changed, Settled], "{:?}", self.told());
        let last = self.told().pop().unwrap().1;
        self.forget();
        (last.causes.clone(), last)
    }

    async fn causes(&self, change: impl FnOnce(&mut Scene)) -> Vec<NetworkCause> {
        self.change(change);
        self.settle().await;
        self.change_told().0
    }

    async fn says_nothing(&self, change: impl FnOnce(&mut Scene)) {
        self.change(change);
        self.settle().await;
        assert_eq!(self.told(), []);
    }
}

fn address(text: &str) -> Address {
    let (ip, prefix) = text.split_once('/').unwrap();
    Address {
        ip: ip.parse().unwrap(),
        prefix: prefix.parse().unwrap(),
    }
}

fn card(name: &str, addresses: &[&str]) -> Card {
    Card {
        name: name.to_owned(),
        id: name.bytes().map(u64::from).sum(),
        is_usable: true,
        is_tunnel: name.contains("tun") || name == "myntra0",
        addresses: addresses.iter().map(|text| address(text)).collect(),
        ..Card::default()
    }
}

fn route(card: &str, gateway: &str, metric: u32) -> Route {
    Route {
        is_ipv6: gateway.contains(':'),
        prefix: 0,
        card: card.to_owned(),
        gateway: (!gateway.is_empty()).then(|| gateway.to_owned()),
        metric,
        is_main: true,
    }
}

fn at_home() -> Scene {
    Scene {
        cards: vec![
            card("lo", &["127.0.0.1/8"]),
            card(
                "eth0",
                &["192.168.1.20/24", "2001:db8::20/64", "fe80::1/64"],
            ),
            card("wlan0", &[]),
        ],
        routes: vec![
            route("eth0", "192.168.1.1", 100),
            route("eth0", "fe80::ff", 100),
        ],
        servers: vec!["192.168.1.1".to_owned()],
    }
}

fn of<'a>(scene: &'a mut Scene, name: &str) -> &'a mut Card {
    scene
        .cards
        .iter_mut()
        .find(|card| card.name == name)
        .unwrap()
}

fn unplug(scene: &mut Scene) {
    let eth0 = of(scene, "eth0");
    eth0.is_usable = false;
    eth0.link_changes += 1;
}

fn plug_in(scene: &mut Scene) {
    let eth0 = of(scene, "eth0");
    eth0.is_usable = true;
    eth0.link_changes += 1;
}

fn join_wireless(scene: &mut Scene) {
    of(scene, "wlan0").addresses = vec![address("10.0.0.7/24")];
    scene.routes.push(route("wlan0", "10.0.0.1", 50));
}

#[tokio::test(start_paused = true)]
async fn the_first_look_is_no_change() {
    let computer = Computer::before(at_home());
    computer.run();
    computer.settle().await;
    let (at, moment) = computer.told().pop().unwrap();
    assert_eq!(at, Duration::ZERO);
    assert_eq!(moment.phase, Baseline);
    assert_eq!(moment.causes, []);
    assert!(moment.online && !moment.other_vpn);
    assert_eq!(moment.sequence, 0);
}

#[tokio::test(start_paused = true)]
async fn another_way_out_is_told_at_once_and_again_when_it_is_quiet() {
    let computer = Computer::start().await;
    let changed = computer.start.elapsed();
    computer.change(join_wireless);
    computer.settle().await;
    let told = computer.told();
    let after: Vec<_> = told.iter().map(|(at, _)| *at - changed).collect();
    assert_eq!(after.len(), 2);
    assert!(after[0] <= Duration::from_millis(100), "{after:?}");
    assert!(after[1] >= Duration::from_millis(300), "{after:?}");
    assert!(after[1] <= Duration::from_millis(400), "{after:?}");
    assert_eq!(told[0].1.causes, [Routes]);
    let numbers: Vec<_> = told.iter().map(|(_, moment)| moment.sequence).collect();
    assert_eq!(numbers, [1, 2]);
    assert_eq!(computer.change_told().0, [Routes]);
}

#[tokio::test(start_paused = true)]
async fn many_small_steps_are_one_change() {
    let computer = Computer::start().await;
    computer.change(|scene| scene.routes.clear());
    for step in [20, 150, 200] {
        sleep(Duration::from_millis(step)).await;
        computer.change(|scene| {
            let host = scene.routes.len() + 7;
            of(scene, "wlan0").addresses = vec![address(&format!("10.0.0.{host}/24"))];
            scene.routes.push(route("wlan0", "10.0.0.1", 50));
            scene.servers = vec!["10.0.0.1".to_owned()];
        });
    }
    computer.settle().await;
    assert_eq!(computer.change_told().0, [Routes, Addresses, Dns]);
}

#[tokio::test(start_paused = true)]
async fn a_network_that_never_rests_is_told_every_second() {
    let computer = Computer::start().await;
    let start = computer.start.elapsed();
    for round in 0..40 {
        let host = round % 200 + 2;
        computer.change(|scene| {
            of(scene, "eth0").addresses = vec![address(&format!("192.168.1.{host}/24"))];
        });
        sleep(Duration::from_millis(100)).await;
    }
    computer.settle().await;
    let settled: Vec<_> = computer
        .told()
        .iter()
        .filter(|(_, moment)| moment.phase == Settled)
        .map(|(at, _)| *at - start)
        .collect();
    assert!(settled[0] <= Duration::from_millis(1030), "{settled:?}");
    assert!((4..=5).contains(&settled.len()), "{settled:?}");
}

#[tokio::test(start_paused = true)]
async fn the_same_cable_out_and_in_again_counts() {
    let computer = Computer::start().await;
    computer.change(unplug);
    computer.settle().await;
    let (causes, moment) = computer.change_told();
    assert_eq!(causes, [Routes, Link]);
    assert!(!moment.online);
    computer.change(plug_in);
    computer.settle().await;
    let (causes, moment) = computer.change_told();
    assert_eq!(causes, [Routes, Link]);
    assert!(moment.online);
}

/// At home and in a café the router is often 192.168.1.1, and gives the same address.
#[tokio::test(start_paused = true)]
async fn a_network_that_looks_the_same_counts_when_the_link_was_down() {
    let computer = Computer::start().await;
    let causes = computer
        .causes(|scene| {
            unplug(scene);
            plug_in(scene);
        })
        .await;
    assert_eq!(causes, [Link]);
}

#[tokio::test(start_paused = true)]
async fn a_network_that_is_back_within_a_change_is_told_at_once() {
    let computer = Computer::start().await;
    computer.change(unplug);
    sleep(Duration::from_millis(200)).await;
    let back = computer.start.elapsed();
    computer.change(plug_in);
    computer.settle().await;
    let told = computer.told();
    assert_eq!(computer.phases(), [Changed, Changed, Settled]);
    assert!(!told[0].1.online && told[1].1.online && told[2].1.online);
    assert!(told[1].0 - back <= Duration::from_millis(100));
}

#[tokio::test(start_paused = true)]
async fn what_does_not_lead_out_is_not_told() {
    let computer = Computer::start().await;
    let looks = computer.script().looks;
    for round in 0..50 {
        computer.change(|scene| {
            let name = format!("veth{round}");
            scene.cards.push(card(&name, &["172.17.0.1/16"]));
        });
        sleep(Duration::from_millis(7)).await;
    }
    computer
        .says_nothing(|scene| scene.cards.retain(|card| !card.name.starts_with("veth")))
        .await;
    let looks = computer.script().looks - looks;
    assert!(looks <= 20, "{looks} looks for 50 containers");
    // A dearer way out, a stronger signal and a lease that was made longer.
    computer
        .says_nothing(|scene| scene.routes.push(route("wlan0", "10.0.0.1", 600)))
        .await;
    computer.says_nothing(|_| {}).await;
    computer
        .says_nothing(|scene| of(scene, "wlan0").link_changes += 2)
        .await;
}

#[tokio::test(start_paused = true)]
async fn addresses_and_servers_of_the_way_out_count() {
    let computer = Computer::start().await;
    let another = address("192.168.1.99/24");
    let add = |scene: &mut Scene| of(scene, "eth0").addresses.push(another);
    assert_eq!(computer.causes(add).await, [Addresses]);
    let remove = |scene: &mut Scene| {
        of(scene, "eth0").addresses.pop();
    };
    assert_eq!(computer.causes(remove).await, [Addresses]);
    let of_link = |scene: &mut Scene| of(scene, "eth0").addresses.push(address("fe80::2/64"));
    computer.says_nothing(of_link).await;
    let ask = |scene: &mut Scene| scene.servers = vec!["9.9.9.9".to_owned()];
    assert_eq!(computer.causes(ask).await, [Dns]);
    let in_order = |scene: &mut Scene| {
        scene.servers = vec!["9.9.9.9".to_owned(), "1.1.1.1".to_owned()];
    };
    assert_eq!(computer.causes(in_order).await, [Dns]);
    computer.says_nothing(|scene| scene.servers.reverse()).await;
    let of_card = |scene: &mut Scene| of(scene, "eth0").servers = vec!["8.8.8.8".to_owned()];
    assert_eq!(computer.causes(of_card).await, [Dns]);
    let elsewhere = |scene: &mut Scene| of(scene, "wlan0").servers = vec!["8.8.4.4".to_owned()];
    computer.says_nothing(elsewhere).await;
}

/// macOS lists none while our own card has the traffic and brings no server.
#[tokio::test(start_paused = true)]
async fn servers_that_nobody_lists_for_a_while_are_no_other_servers() {
    let computer = Computer::start().await;
    let listed = |servers: &'static [&str]| {
        move |scene: &mut Scene| {
            scene.servers = servers.iter().map(|&server| server.to_owned()).collect();
        }
    };
    assert_eq!(computer.causes(listed(&["9.9.9.9"])).await, [Dns]);
    computer.says_nothing(listed(&[])).await;
    computer.says_nothing(listed(&["9.9.9.9"])).await;
    computer.says_nothing(listed(&[])).await;
    assert_eq!(computer.causes(listed(&["1.1.1.1"])).await, [Dns]);
}

#[tokio::test(start_paused = true)]
async fn another_router_or_another_card_of_the_same_name_counts() {
    let computer = Computer::start().await;
    let router = |scene: &mut Scene| scene.routes[0].gateway = Some("192.168.1.254".to_owned());
    assert_eq!(computer.causes(router).await, [Routes]);
    let again = |scene: &mut Scene| of(scene, "eth0").id += 1;
    assert_eq!(computer.causes(again).await, [Routes]);
}

#[tokio::test(start_paused = true)]
async fn the_cheapest_way_out_that_can_be_used_is_the_one() {
    let computer = Computer::start().await;
    let both = |scene: &mut Scene| {
        of(scene, "wlan0").is_usable = false;
        join_wireless(scene);
    };
    computer.says_nothing(both).await;
    let reach = |scene: &mut Scene| of(scene, "wlan0").is_usable = true;
    assert_eq!(computer.causes(reach).await, [Routes]);
    let cheaper = |scene: &mut Scene| scene.routes[0].metric = 10;
    assert_eq!(computer.causes(cheaper).await, [Routes]);
}

#[tokio::test(start_paused = true)]
async fn ipv6_without_an_address_is_no_way_out() {
    let computer = Computer::start().await;
    let only_announced = |scene: &mut Scene| {
        scene.routes.remove(0);
        of(scene, "eth0").addresses = vec![address("fe80::1/64")];
    };
    computer.change(only_announced);
    computer.settle().await;
    assert!(!computer.change_told().1.online);
}

fn our_tunnel(scene: &mut Scene, name: &str) {
    let mut card = card(name, &["10.117.0.1/30", "fd00:117::1/126"]);
    card.is_tunnel = true;
    scene.cards.push(card);
    scene.routes.push(Route {
        prefix: 1,
        ..route(name, "", 0)
    });
    scene.routes.push(Route {
        is_main: false,
        ..route(name, "", 0)
    });
    scene.servers.insert(0, "10.117.0.2".to_owned());
}

fn without_our_tunnel(scene: &mut Scene, name: &str) {
    scene.cards.retain(|card| card.name != name);
    scene.routes.retain(|route| route.card != name);
}

#[tokio::test(start_paused = true)]
async fn our_own_vpn_is_not_told() {
    let computer = Computer::start().await;
    computer.bell.own(Some("myntra0".to_owned()));
    for only_ours in [false, true] {
        let before = computer.script().scene.clone();
        computer
            .says_nothing(|scene| {
                our_tunnel(scene, "myntra0");
                if only_ours {
                    scene.servers.truncate(1);
                }
            })
            .await;
        // The card goes first, and its server a moment later.
        computer
            .says_nothing(|scene| without_our_tunnel(scene, "myntra0"))
            .await;
        computer.says_nothing(|scene| *scene = before).await;
    }
}

#[tokio::test(start_paused = true)]
async fn what_happens_below_our_own_vpn_is_told() {
    let computer = Computer::start().await;
    computer.bell.own(Some("myntra0".to_owned()));
    computer
        .says_nothing(|scene| our_tunnel(scene, "myntra0"))
        .await;
    assert_eq!(computer.causes(join_wireless).await, [Routes]);
    computer.change(|scene| {
        unplug(scene);
        of(scene, "wlan0").is_usable = false;
    });
    computer.settle().await;
    let (causes, moment) = computer.change_told();
    assert_eq!(causes, [Routes, Link]);
    assert!(!moment.online && !moment.other_vpn);
}

#[tokio::test(start_paused = true)]
async fn our_own_vpn_may_lose_its_name_before_it_is_gone() {
    let computer = Computer::start().await;
    computer.bell.own(Some("utun7".to_owned()));
    computer
        .says_nothing(|scene| our_tunnel(scene, "utun7"))
        .await;
    computer.bell.own(None);
    computer.says_nothing(|_| {}).await;
    computer
        .says_nothing(|scene| without_our_tunnel(scene, "utun7"))
        .await;
    // Somebody else gets the same name now.
    computer.change(|scene| our_tunnel(scene, "utun7"));
    computer.settle().await;
    let (causes, moment) = computer.change_told();
    assert_eq!(causes, [OtherVpn]);
    assert!(moment.other_vpn);
}

#[tokio::test(start_paused = true)]
async fn a_name_that_comes_late_takes_back_what_was_told() {
    let computer = Computer::start().await;
    computer.change(|scene| our_tunnel(scene, "utun7"));
    computer.settle().await;
    assert!(computer.change_told().1.other_vpn);
    computer.bell.own(Some("utun7".to_owned()));
    computer.settle().await;
    assert!(!computer.change_told().1.other_vpn);
}

#[tokio::test(start_paused = true)]
async fn a_name_does_not_hide_a_change_that_comes_with_it() {
    let computer = Computer::start().await;
    computer.bell.own(Some("myntra0".to_owned()));
    assert_eq!(computer.causes(join_wireless).await, [Routes]);
}

#[tokio::test(start_paused = true)]
async fn a_name_from_before_the_start_is_known_from_the_start() {
    let mut scene = at_home();
    our_tunnel(&mut scene, "myntra0");
    let computer = Computer::before(scene);
    computer.bell.own(Some("myntra0".to_owned()));
    computer.run();
    computer.settle().await;
    let told = computer.told();
    assert_eq!(computer.phases(), [Baseline]);
    assert!(!told[0].1.other_vpn);
}

#[tokio::test(start_paused = true)]
async fn another_vpn_is_told_however_it_takes_the_traffic() {
    let whole = |scene: &mut Scene| scene.routes.push(route("tun9", "10.8.0.1", 1));
    let halves = |scene: &mut Scene| {
        scene.routes.push(Route {
            prefix: 2,
            ..route("tun9", "10.8.0.1", 900)
        });
    };
    let apart = |scene: &mut Scene| {
        scene.routes.push(Route {
            is_main: false,
            ..route("tun9", "", 0)
        });
    };
    type Connect = fn(&mut Scene);
    let ways: [(Connect, &[NetworkCause]); 3] = [
        (whole, &[Routes, OtherVpn]),
        (halves, &[OtherVpn]),
        (apart, &[OtherVpn]),
    ];
    for (connect, causes) in ways {
        let computer = Computer::start().await;
        computer
            .says_nothing(|scene| scene.cards.push(card("tun9", &["10.8.0.2/24"])))
            .await;
        computer.change(connect);
        computer.settle().await;
        let (told, moment) = computer.change_told();
        assert_eq!(told, causes);
        assert!(moment.other_vpn && moment.online);
        computer.change(|scene| without_our_tunnel(scene, "tun9"));
        computer.settle().await;
        let (told, moment) = computer.change_told();
        assert_eq!(told, causes);
        assert!(!moment.other_vpn && moment.online);
    }
}

#[tokio::test(start_paused = true)]
async fn a_vpn_to_one_company_does_not_have_the_traffic() {
    let computer = Computer::start().await;
    computer
        .says_nothing(|scene| {
            scene.cards.push(card("tun9", &["10.8.0.2/24"]));
            scene.routes.push(route("tun9", "10.8.0.1", 900));
        })
        .await;
}

#[tokio::test(start_paused = true)]
async fn waking_up_is_told_once_though_the_network_is_the_same() {
    let computer = Computer::start().await;
    computer.bell.woke();
    sleep(Duration::from_millis(10)).await;
    computer.bell.woke();
    computer.settle().await;
    assert_eq!(computer.change_told().0, [Woke]);
}

#[tokio::test(start_paused = true)]
async fn nothing_happens_while_nothing_happens() {
    let computer = Computer::start().await;
    let looks = computer.script().looks;
    sleep(Duration::from_secs(3600)).await;
    assert_eq!(computer.script().looks, looks);
    assert_eq!(computer.told(), []);
}

#[tokio::test(start_paused = true)]
async fn one_who_went_deaf_listens_again_and_has_missed_nothing() {
    let computer = Computer::start().await;
    let start = computer.start.elapsed();
    {
        let mut script = computer.script();
        script.listens.clear();
        script.deaf = 7;
    }
    computer
        .bell
        .deaf(Failure::new(FailureKind::Closed, "network.test"));
    sleep(Duration::from_secs(130)).await;
    let listens = computer.script().listens.clone();
    let mut before = start;
    let pauses: Vec<_> = listens
        .iter()
        .map(|at| {
            (*at - std::mem::replace(&mut before, *at))
                .as_secs_f64()
                .round()
        })
        .collect();
    assert_eq!(pauses, [1., 2., 4., 8., 16., 30., 30., 30.]);
    assert_eq!(computer.change_told().0, [WatchRestarted]);

    let computer = Computer::start().await;
    computer
        .bell
        .deaf(Failure::new(FailureKind::Closed, "network.test"));
    sleep(Duration::from_millis(500)).await;
    join_wireless(&mut computer.script().scene);
    computer.settle().await;
    assert_eq!(computer.change_told().0, [Routes, WatchRestarted]);
}

#[tokio::test(start_paused = true)]
async fn one_who_was_well_for_long_starts_over_with_short_pauses() {
    let computer = Computer::start().await;
    for _ in 0..3 {
        computer.script().listens.clear();
        let broken = computer.start.elapsed();
        computer
            .bell
            .deaf(Failure::new(FailureKind::Closed, "network.test"));
        sleep(Duration::from_secs(60)).await;
        let listens = computer.script().listens.clone();
        assert_eq!(listens.len(), 1);
        assert!(listens[0] - broken < Duration::from_millis(1100));
    }
}

#[tokio::test(start_paused = true)]
async fn one_who_cannot_listen_still_says_how_it_is() {
    let computer = Computer::before(at_home());
    computer.script().deaf = 3;
    computer.run();
    sleep(Duration::from_millis(500)).await;
    assert_eq!(computer.phases(), [Baseline]);
    join_wireless(&mut computer.script().scene);
    computer.settle().await;
    computer.settle().await;
    let causes: Vec<_> = computer
        .told()
        .into_iter()
        .map(|(_, moment)| moment.causes)
        .collect();
    assert_eq!(causes.len(), 5, "{causes:?}");
    assert_eq!(causes[2], [Routes]);
    assert_eq!(causes[4], [WatchRestarted]);
}

#[tokio::test(start_paused = true)]
async fn one_who_cannot_look_finishes_what_was_begun_and_tries_again() {
    let computer = Computer::start().await;
    computer.change(join_wireless);
    sleep(Duration::from_millis(100)).await;
    computer.script().blind = 1;
    computer.settle().await;
    let told = computer.told();
    assert_eq!(computer.phases(), [Changed, Settled, Changed, Settled]);
    assert_eq!(told[3].1.causes, [WatchRestarted]);

    let computer = Computer::before(at_home());
    computer.script().blind = 2;
    computer.run();
    computer.settle().await;
    assert_eq!(computer.phases(), [Baseline]);
}
