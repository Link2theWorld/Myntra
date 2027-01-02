//! The keeper on a computer that is made up, where anything can be refused, and where
//! Myntra can be killed between any two steps.

use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::panic::{AssertUnwindSafe, catch_unwind, panic_any};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use serde_json::json;

use super::keeper::{Around, Keeper, Next, USUAL_PORT, nothing};
use super::layout::tests::{EVERY, of_the_user, untouched};
use super::layout::{Layout, piece};
use super::process::Process;
use super::record::{Kept, Lock, Record, Shelf};
use super::system::{Place, Settings, System};
use super::watch::{Stage, watch};
use super::words::Answer;
use crate::api::proxy::{ProxyHold, ProxyNotice, ProxyOutcome, ProxyReport};
use crate::base::{Failure, FailureKind};
use crate::wiring::Farewell;

const PORT: u16 = 17890;
const LIMIT: Duration = Duration::from_secs(2);

struct Killed;

#[derive(Default)]
struct World {
    places: Vec<(Place, Settings)>,
    /// What the programs that are running go by.
    known: Vec<Settings>,
    /// In another network location: known, and not to be changed from here.
    out_of_reach: BTreeSet<String>,
    refusing: BTreeSet<String>,
    writes_to_lose: usize,
    is_full: bool,
    listening: BTreeSet<u16>,
    asked: BTreeMap<u16, usize>,
    alive: BTreeSet<u32>,
    /// By their number, the Myntra each of them looks at.
    watchers: BTreeMap<u32, u32>,
    last_pid: u32,
    disk: Option<Vec<u8>>,
    saves: usize,
    writes: usize,
    finishes: usize,
    /// Killed when they are used up.
    steps: Option<usize>,
}

#[derive(Clone, Default)]
struct Computer(Arc<Mutex<World>>);

impl Computer {
    fn with(layout: Layout, settings: impl IntoIterator<Item = Settings>) -> Self {
        let computer = Self::default();
        computer.world().listening.insert(PORT);
        for (at, settings) in settings.into_iter().enumerate() {
            computer.add(layout, at, settings);
        }
        computer
    }

    fn add(&self, layout: Layout, at: usize, settings: Settings) {
        let place = Place {
            id: format!("id-{at}"),
            name: format!("name {at}"),
            layout,
            is_unsure: false,
            is_copy: false,
        };
        let mut world = self.world();
        world.known.push(settings.clone());
        world.places.push((place, settings));
    }

    fn world(&self) -> MutexGuard<'_, World> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn settings(&self) -> Vec<Settings> {
        let world = self.world();
        world.places.iter().map(|(_, now)| now.clone()).collect()
    }

    /// As [`Self::settings`], which everybody has to know of by now.
    fn known_settings(&self) -> Vec<Settings> {
        let settings = self.settings();
        assert_eq!(self.world().known, settings, "nobody was told");
        settings
    }

    fn step(&self) {
        let is_over = match &mut self.world().steps {
            Some(0) => true,
            Some(left) => {
                *left -= 1;
                false
            }
            None => false,
        };
        if is_over {
            panic_any(Killed);
        }
    }

    fn born(&self) -> Process {
        let mut world = self.world();
        world.last_pid += 1;
        let pid = world.last_pid;
        world.alive.insert(pid);
        Process { pid, started: 1 }
    }

    fn start(&self) -> Myntra {
        let me = self.born();
        Myntra {
            computer: self.clone(),
            me,
            keeper: Keeper::new(
                self.clone(),
                self.clone(),
                Here {
                    computer: self.clone(),
                    me,
                    watcher: None,
                },
            ),
        }
    }

    /// Those that have nobody to look at any more, and have done what there was to do.
    fn end_idle_watchers(&self) {
        let world = &mut *self.world();
        for (watcher, owner) in &world.watchers {
            if !world.alive.contains(owner) {
                world.alive.remove(watcher);
            }
        }
    }

    fn record(&self) -> Option<Record> {
        let disk = self.world().disk.clone()?;
        serde_json::from_slice(&disk).ok()
    }

    fn is_ours(&self, port: u16) -> bool {
        let world = self.world();
        world.places.iter().all(|(place, now)| {
            let ours = place.layout.ours(now, port, &[]).settings;
            let list = [piece::BYPASS, piece::GNOME_BYPASS, piece::KDE_BYPASS];
            now.iter()
                .all(|(name, value)| ours[name] == *value || list.contains(&name.as_str()))
        })
    }
}

impl System for Computer {
    fn places(&mut self) -> Result<Vec<Place>, Failure> {
        let world = self.world();
        let places = world.places.iter().map(|(place, _)| place.clone());
        Ok(places
            .filter(|place| !world.out_of_reach.contains(&place.id))
            .collect())
    }

    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure> {
        let world = self.world();
        if world.out_of_reach.contains(&place.id) {
            return Err(Failure::new(FailureKind::NotReady, "test.elsewhere"));
        }
        let found = world.places.iter().find(|(known, _)| known.id == place.id);
        Ok(found.map(|(_, now)| now.clone()))
    }

    fn write(&mut self, place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure> {
        if self.world().refusing.contains(&place.id) {
            return Err(Failure::new(FailureKind::Denied, "test.refused").with_os_code(5));
        }
        let mut steps = Vec::new();
        for (name, value) in then {
            let before = now.get(name);
            if before == Some(value) {
                continue;
            }
            // To write an address switches it on there.
            let is_moved = |key: &str| before.is_some_and(|before| before[key] != value[key]);
            if place.layout == Layout::Mac
                && value["on"] == false
                && ["host", "port", "url"].into_iter().any(is_moved)
            {
                let mut on = value.clone();
                on["on"] = true.into();
                steps.push((name, on));
            }
            steps.push((name, value.clone()));
        }
        for (name, value) in steps {
            self.step();
            let mut world = self.world();
            world.writes += 1;
            if world.writes_to_lose > 0 {
                world.writes_to_lose -= 1;
                continue;
            }
            for (known, settings) in &mut world.places {
                if known.id == place.id {
                    settings.insert(name.clone(), value.clone());
                }
            }
        }
        Ok(())
    }

    fn finish(&mut self) -> Result<(), Failure> {
        self.step();
        let known = self.settings();
        let mut world = self.world();
        world.known = known;
        world.finishes += 1;
        Ok(())
    }
}

impl Shelf for Computer {
    fn lock(&mut self, _: Duration) -> Result<Lock, Failure> {
        Ok(Lock::pretended())
    }

    fn load(&mut self) -> Result<Kept, Failure> {
        let disk = self.world().disk.clone();
        Ok(match disk {
            None => Kept::Nothing,
            Some(disk) => serde_json::from_slice(&disk).map_or(Kept::Unreadable, Kept::Record),
        })
    }

    fn save(&mut self, record: &Record) -> Result<(), Failure> {
        self.step();
        let mut world = self.world();
        if world.is_full {
            return Err(Failure::new(FailureKind::Other, "test.full"));
        }
        world.disk = Some(serde_json::to_vec(record).unwrap());
        world.saves += 1;
        drop(world);
        self.step();
        Ok(())
    }

    fn clear(&mut self) -> Result<(), Failure> {
        self.step();
        self.world().disk = None;
        self.step();
        Ok(())
    }
}

struct Here {
    computer: Computer,
    me: Process,
    watcher: Option<Process>,
}

impl Around for Here {
    fn me(&self) -> Process {
        self.me
    }

    fn is_alive(&mut self, process: &Process) -> bool {
        self.computer.world().alive.contains(&process.pid)
    }

    fn stop(&mut self, process: &Process) {
        self.computer.world().alive.remove(&process.pid);
    }

    fn watcher(&mut self) -> Option<Process> {
        self.computer.step();
        if self.watcher.is_none() {
            let watcher = self.computer.born();
            self.computer
                .world()
                .watchers
                .insert(watcher.pid, self.me.pid);
            self.watcher = Some(watcher);
        }
        self.watcher
    }

    fn dismiss_watcher(&mut self) {
        if let Some(watcher) = self.watcher.take() {
            self.stop(&watcher);
        }
    }

    fn answers(&mut self, port: u16, _: Duration) -> bool {
        self.computer.world().listening.contains(&port)
    }

    fn is_silent(&mut self, port: u16, _: Duration) -> bool {
        let mut world = self.computer.world();
        *world.asked.entry(port).or_default() += 1;
        !world.listening.contains(&port)
    }
}

/// One run of the program.
struct Myntra {
    computer: Computer,
    me: Process,
    keeper: Keeper<Computer, Computer, Here>,
}

impl Myntra {
    fn take_over(&mut self, port: u16) -> Result<ProxyReport, Failure> {
        let list = ["localhost".to_owned(), "10.*".to_owned()];
        self.keeper.take_over(port, &list, &|| false)
    }

    fn restore(&mut self) -> Result<ProxyReport, Failure> {
        self.keeper.restore(LIMIT)
    }

    fn clear_leftovers(&mut self) -> Result<ProxyReport, Failure> {
        self.keeper.clear_leftovers(PORT, LIMIT)
    }

    fn die(self) {
        self.computer.world().alive.remove(&self.me.pid);
    }

    /// Whether it got through before its steps ran out.
    fn survives(mut self, steps: usize, work: impl FnOnce(&mut Self)) -> bool {
        self.computer.world().steps = Some(steps);
        let result = catch_unwind(AssertUnwindSafe(|| work(&mut self)));
        self.computer.world().steps = None;
        self.die();
        match result {
            Ok(()) => true,
            Err(reason) if reason.is::<Killed>() => false,
            Err(reason) => std::panic::resume_unwind(reason),
        }
    }
}

/// What the watcher does, in a process of its own.
fn take_stock(computer: &Computer, now: u64) -> Next {
    let mut watcher = computer.start();
    let next = watcher.keeper.take_stock(now).unwrap();
    watcher.die();
    next
}

fn done() -> ProxyReport {
    ProxyReport {
        outcome: ProxyOutcome::Done,
        ..nothing()
    }
}

fn skipped(report: &ProxyReport) -> Vec<(&str, FailureKind)> {
    let skips = report.skipped.iter();
    skips.map(|skip| (&*skip.place, skip.reason)).collect()
}

/// Kills again and again, a step later every time, until nothing is left to kill.
fn kill_at_every_step(mut trial: impl FnMut(usize) -> bool) {
    let mut steps = 0;
    while !trial(steps) {
        steps += 1;
        assert!(steps < 500, "it never ends");
    }
    assert!(steps > 5, "there was hardly anything to interrupt");
}

fn quietly<T>(work: impl FnOnce() -> T) -> T {
    static HOOK: Mutex<()> = Mutex::new(());
    let _one = HOOK.lock().unwrap_or_else(PoisonError::into_inner);
    let usual = Arc::new(std::panic::take_hook());
    let told = usual.clone();
    std::panic::set_hook(Box::new(move |panic| {
        if !panic.payload().is::<Killed>() {
            told(panic);
        }
    }));
    let result = catch_unwind(AssertUnwindSafe(work));
    std::panic::set_hook(Box::new(move |panic| usual(panic)));
    result.unwrap_or_else(|reason| std::panic::resume_unwind(reason))
}

#[test]
fn whatever_was_there_comes_back() {
    for layout in EVERY {
        let computer = Computer::with(
            layout,
            of_the_user(layout).into_iter().chain([untouched(layout)]),
        );
        let before = computer.settings();
        let mut myntra = computer.start();
        assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::NotHeld));
        assert_eq!(myntra.take_over(PORT).unwrap(), done());
        assert!(computer.is_ours(PORT));
        assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::Held));
        assert_eq!(myntra.restore().unwrap(), done());
        assert_eq!(computer.settings(), before, "{layout:?}");
        assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::NotHeld));
        assert_eq!(computer.world().disk, None);
        assert_eq!(computer.world().alive.len(), 1, "the watcher is gone");
        assert_eq!(myntra.restore().unwrap(), nothing());
    }
}

#[test]
fn a_proxy_of_the_user_is_none_of_our_business() {
    for layout in EVERY {
        let computer = Computer::with(layout, of_the_user(layout));
        let before = computer.settings();
        let mut myntra = computer.start();
        assert_eq!(myntra.restore().unwrap(), nothing());
        assert_eq!(myntra.clear_leftovers().unwrap(), nothing());
        assert_eq!(computer.settings(), before);
        assert_eq!(computer.world().writes, 0);
    }
}

#[test]
fn what_is_right_already_is_not_written_again() {
    for layout in EVERY {
        let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        let count = |computer: &Computer| {
            let world = computer.world();
            (world.writes, world.saves, world.finishes)
        };
        let first = count(&computer);
        assert_eq!(first.2, 1);
        assert_eq!(myntra.take_over(PORT).unwrap(), done());
        assert_eq!(count(&computer), first);
    }
}

#[test]
fn without_a_port_that_answers_nothing_changes() {
    let computer = Computer::with(Layout::Mac, [untouched(Layout::Mac)]);
    computer.world().listening.clear();
    let mut myntra = computer.start();
    let failure = myntra.take_over(PORT).unwrap_err();
    assert_eq!(failure.kind, FailureKind::NotReady);
    assert_eq!(failure.code, "proxy.port-closed");
    assert_eq!(myntra.take_over(0).unwrap_err().kind, FailureKind::Invalid);
    let world = computer.world();
    assert_eq!((world.writes, world.saves), (0, 0));
    assert_eq!(world.alive.len(), 1);
}

#[test]
fn what_the_user_changed_since_stays() {
    for layout in EVERY {
        let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
        let own = of_the_user(layout)[0].clone();
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        computer.world().places[1].1 = own.clone();
        assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::ChangedByOthers));
        let told = ProxyNotice::ChangedByOthers;
        assert_eq!(myntra.keeper.look_after().unwrap(), [told]);
        assert_eq!(myntra.keeper.look_after().unwrap(), [], "once is enough");
        let report = myntra.restore().unwrap();
        assert_eq!(skipped(&report), [("name 1", FailureKind::Busy)]);
        assert_eq!(computer.settings()[0], untouched(layout));
        for (name, value) in &own {
            if computer.settings()[1][name] != *value {
                assert_eq!(untouched(layout)[name], computer.settings()[1][name]);
            }
        }
        assert!(computer.record().is_none());
    }
}

#[test]
fn another_port_does_not_become_what_was_there_before() {
    for layout in EVERY {
        let computer = Computer::with(layout, of_the_user(layout));
        computer.world().listening.insert(PORT + 1);
        let before = computer.settings();
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        myntra.take_over(PORT + 1).unwrap();
        assert!(computer.is_ours(PORT + 1));
        myntra.restore().unwrap();
        assert_eq!(computer.settings(), before);
    }
}

#[test]
fn a_change_that_fails_leaves_the_connected_with_what_they_have() {
    for layout in EVERY {
        for is_lost in [true, false] {
            let computer = Computer::with(layout, of_the_user(layout));
            computer.world().listening.insert(PORT + 1);
            let before = computer.settings();
            let mut myntra = computer.start();
            myntra.take_over(PORT).unwrap();
            let held = computer.settings();
            if is_lost {
                computer.world().writes_to_lose = 1000;
            } else {
                computer.world().refusing = ["id-0", "id-1", "id-2"].map(str::to_owned).into();
            }
            for _ in 0..3 {
                myntra.take_over(PORT + 1).unwrap_err();
            }
            assert_eq!(computer.settings(), held, "{layout:?}");
            assert_eq!(myntra.keeper.look_after().unwrap(), []);
            assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::Held));
            assert_eq!(computer.record().unwrap().port, PORT);
            computer.world().writes_to_lose = 0;
            computer.world().refusing.clear();
            myntra.die();
            assert_eq!(take_stock(&computer, 1000), Next::Reopen);
            assert_eq!(computer.settings(), held);
            let mut again = computer.start();
            again.clear_leftovers().unwrap();
            assert_eq!(again.take_over(PORT + 1).unwrap(), done());
            assert!(computer.is_ours(PORT + 1));
            again.restore().unwrap();
            assert_eq!(computer.settings(), before, "{layout:?}");
        }
    }
}

#[test]
fn a_record_that_cannot_be_written_costs_nobody_their_watcher() {
    let computer = Computer::with(Layout::Mac, [untouched(Layout::Mac)]);
    computer.world().listening.insert(PORT + 1);
    computer.world().is_full = true;
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap_err();
    assert_eq!(computer.world().alive.len(), 1, "there is nothing to watch");
    computer.world().is_full = false;
    myntra.take_over(PORT).unwrap();
    computer.world().is_full = true;
    myntra.take_over(PORT + 1).unwrap_err();
    assert_eq!(computer.world().alive.len(), 2);
    assert!(computer.is_ours(PORT));
}

#[test]
fn one_service_that_refuses_does_not_stop_the_others() {
    let layout = Layout::Mac;
    let five = || Computer::with(layout, (0..5).map(|_| untouched(layout)));
    let computer = five();
    computer.world().refusing.insert("id-2".to_owned());
    let mut myntra = computer.start();
    let report = myntra.take_over(PORT).unwrap();
    assert_eq!(report.outcome, ProxyOutcome::Partly);
    assert_eq!(skipped(&report), [("name 2", FailureKind::Denied)]);
    assert_eq!(report.skipped[0].os_code, Some(5));
    let is_ours = |now: &Settings| layout.ends(now).len() == 3;
    let ours: Vec<bool> = computer.settings().iter().map(is_ours).collect();
    assert_eq!(ours, [true, true, false, true, true]);

    let computer = five();
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    computer.world().refusing.insert("id-2".to_owned());
    let report = myntra.restore().unwrap();
    assert_eq!(skipped(&report), [("name 2", FailureKind::Denied)]);
    let ours: Vec<bool> = computer.settings().iter().map(is_ours).collect();
    assert_eq!(ours, [false, false, true, false, false]);
    assert_eq!(
        computer.record().unwrap().held.len(),
        1,
        "and it is still owed"
    );
    assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::Held));
    computer.world().refusing.clear();
    assert_eq!(myntra.restore().unwrap(), done());
    assert!(!computer.settings().iter().any(is_ours));
    assert!(computer.record().is_none());
}

#[test]
fn when_nothing_can_be_set_it_is_a_failure_and_nothing_is_left() {
    let layout = Layout::Windows;
    let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
    computer.world().refusing = ["id-0", "id-1"].map(str::to_owned).into();
    let before = computer.settings();
    let mut myntra = computer.start();
    assert_eq!(
        myntra.take_over(PORT).unwrap_err().kind,
        FailureKind::Denied
    );
    assert_eq!(computer.settings(), before);
    assert!(computer.record().is_none());
    assert_eq!(computer.world().alive.len(), 1);

    let nowhere = Computer::with(layout, []);
    let failure = nowhere.start().take_over(PORT).unwrap_err();
    assert_eq!(failure.code, "proxy.no-places");
}

#[test]
fn a_copy_alone_is_not_enough() {
    let computer = Computer::with(Layout::Kde, [untouched(Layout::Kde)]);
    computer.add(Layout::Gnome, 1, untouched(Layout::Gnome));
    computer.world().places[1].0.is_copy = true;
    computer.world().refusing.insert("id-0".to_owned());
    let before = computer.settings();
    let mut myntra = computer.start();
    let failure = myntra.take_over(PORT).unwrap_err();
    assert_eq!(failure.code, "test.refused");
    assert_eq!(computer.settings(), before);
    computer.world().refusing.clear();
    assert_eq!(myntra.take_over(PORT).unwrap(), done());
}

#[test]
fn a_change_that_got_lost_is_made_again() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout)]);
    computer.world().writes_to_lose = 2;
    let mut myntra = computer.start();
    assert_eq!(myntra.take_over(PORT).unwrap(), done());
    assert!(computer.is_ours(PORT));
    computer.world().writes_to_lose = 1000;
    let failure = myntra.restore().unwrap_err();
    assert_eq!(failure.code, "proxy.not-taken");
    computer.world().writes_to_lose = 0;
    assert_eq!(myntra.restore().unwrap(), done());
    assert_eq!(computer.settings(), [untouched(layout)]);
}

#[test]
fn killed_anywhere_while_taking_over_nobody_gets_around_the_proxy() {
    quietly(|| {
        for layout in EVERY {
            kill_at_every_step(|steps| {
                let all = [untouched(layout), of_the_user(layout)[0].clone()];
                let computer = Computer::with(layout, all);
                let before = computer.settings();
                let survived = computer.start().survives(steps, |myntra| {
                    myntra.take_over(PORT).unwrap();
                });
                let reached = computer.settings();
                let next = take_stock(&computer, 1000);
                assert_eq!(computer.settings(), reached, "the watcher left it alone");
                let mut again = computer.start();
                assert_eq!(again.clear_leftovers().unwrap(), nothing());
                if computer.record().is_some() {
                    assert_eq!(next, Next::Reopen);
                    assert!(computer.is_ours(PORT), "{layout:?} after {steps}");
                    assert_eq!(again.keeper.inspect(), Ok(ProxyHold::Held));
                } else {
                    assert_eq!((next, &computer.settings()), (Next::Nothing, &before));
                }
                assert_eq!(again.take_over(PORT).unwrap(), done());
                computer.known_settings();
                assert_eq!(again.restore().unwrap(), done());
                assert_eq!(
                    computer.known_settings(),
                    before,
                    "{layout:?} after {steps}"
                );
                survived
            });
        }
    });
}

#[test]
fn killed_anywhere_while_changing_the_port_it_still_comes_back() {
    quietly(|| {
        for layout in EVERY {
            kill_at_every_step(|steps| {
                let computer = Computer::with(layout, of_the_user(layout));
                computer.world().listening.insert(PORT + 1);
                let before = computer.settings();
                let mut myntra = computer.start();
                myntra.take_over(PORT).unwrap();
                let survived = myntra.survives(steps, |myntra| {
                    myntra.take_over(PORT + 1).unwrap();
                });
                let mut again = computer.start();
                again.clear_leftovers().unwrap();
                assert_eq!(again.keeper.inspect(), Ok(ProxyHold::Held));
                for now in computer.known_settings() {
                    assert!(!layout.ends(&now).is_empty(), "{layout:?} after {steps}");
                }
                again.restore().unwrap();
                assert_eq!(
                    computer.known_settings(),
                    before,
                    "{layout:?} after {steps}"
                );
                survived
            });
        }
    });
}

#[test]
fn killed_anywhere_while_putting_it_back_somebody_finishes() {
    quietly(|| {
        for layout in EVERY {
            for has_watcher in [true, false] {
                kill_at_every_step(|steps| {
                    let computer = Computer::with(layout, of_the_user(layout));
                    let before = computer.settings();
                    let mut myntra = computer.start();
                    myntra.take_over(PORT).unwrap();
                    let held = computer.settings();
                    let survived = myntra.survives(steps, |myntra| {
                        myntra.restore().unwrap();
                    });
                    if has_watcher {
                        match take_stock(&computer, 1000) {
                            // It had not said yet that it wanted to go.
                            Next::Reopen => assert_eq!(computer.settings(), held),
                            _ => assert_eq!(computer.settings(), before),
                        }
                    }
                    let mut again = computer.start();
                    again.clear_leftovers().unwrap();
                    if computer.record().is_some() {
                        assert_eq!(computer.settings(), held);
                        again.restore().unwrap();
                    }
                    assert_eq!(
                        computer.known_settings(),
                        before,
                        "{layout:?} after {steps}"
                    );
                    survived
                });
            }
        }
    });
}

#[test]
fn even_who_finishes_it_can_be_killed() {
    quietly(|| {
        let layout = Layout::Gnome;
        kill_at_every_step(|steps| {
            let computer = Computer::with(layout, of_the_user(layout));
            let before = computer.settings();
            let mut myntra = computer.start();
            myntra.take_over(PORT).unwrap();
            assert!(!myntra.survives(3, |myntra| drop(myntra.restore())));
            let survived = computer.start().survives(steps, |watcher| {
                assert_eq!(watcher.keeper.take_stock(1000), Ok(Next::Finish));
            });
            computer.start().clear_leftovers().unwrap();
            assert_eq!(computer.known_settings(), before);
            survived
        });
    });
}

#[test]
fn a_death_opens_it_again_and_a_second_one_asks() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout)]);
    let before = computer.settings();
    let mut now = 1000;
    for _ in 0..20 {
        let mut myntra = computer.start();
        myntra.clear_leftovers().unwrap();
        myntra.take_over(PORT).unwrap();
        myntra.die();
        assert_eq!(take_stock(&computer, now), Next::Reopen);
        assert!(computer.is_ours(PORT));
        now += 61;
    }
    computer.start().clear_leftovers().unwrap();
    computer.world().alive.clear();
    assert_eq!(take_stock(&computer, now - 2), Next::Ask);
    assert!(computer.is_ours(PORT));

    let mut watcher = computer.start();
    assert_eq!(watcher.keeper.try_again(now), Ok(true));
    assert_eq!(watcher.keeper.take_stock(now + 30), Ok(Next::Ask));
    watcher.keeper.let_go().unwrap();
    assert_eq!(computer.settings(), before);
    assert_eq!(watcher.keeper.try_again(now), Ok(false));
}

#[test]
fn the_watcher_leaves_a_new_myntra_alone() {
    let layout = Layout::Kde;
    let computer = Computer::with(layout, [untouched(layout)]);
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    myntra.die();
    let mut next = computer.start();
    next.clear_leftovers().unwrap();
    assert_eq!(take_stock(&computer, 1000), Next::Nothing);
    assert_eq!(
        computer.world().alive.len(),
        2,
        "one Myntra and one watcher"
    );

    let mut third = computer.start();
    assert_eq!(third.clear_leftovers().unwrap(), nothing());
    assert_eq!(third.restore().unwrap(), nothing());
    assert_eq!(third.keeper.inspect(), Ok(ProxyHold::NotHeld));
    let failure = third.take_over(PORT).unwrap_err();
    assert_eq!(failure.code, "proxy.in-use");
    assert!(computer.is_ours(PORT));
}

#[test]
fn an_update_keeps_the_proxy_and_opens_nothing() {
    let layout = Layout::Windows;
    for stands_down in [false, true] {
        let computer = Computer::with(layout, [untouched(layout)]);
        let mut old = computer.start();
        old.take_over(PORT).unwrap();
        if stands_down {
            old.keeper.stand_down().unwrap();
            assert_eq!(computer.world().alive.len(), 1);
        } else {
            old.keeper.set_leaving(Some(Farewell::Update)).unwrap();
        }
        old.die();
        assert_eq!(take_stock(&computer, 1000), Next::Nothing);
        assert!(computer.is_ours(PORT));

        let mut new = computer.start();
        assert_eq!(new.clear_leftovers().unwrap(), nothing());
        assert_eq!(new.keeper.inspect(), Ok(ProxyHold::Held));
        assert!(computer.record().unwrap().watcher.is_some());
        new.restore().unwrap();
        assert_eq!(computer.settings(), [untouched(layout)]);
    }
}

#[test]
fn who_quits_and_does_not_get_to_the_end_of_it_still_has_the_proxy_put_back() {
    for layout in EVERY {
        for has_watcher in [true, false] {
            let computer = Computer::with(layout, of_the_user(layout));
            let before = computer.settings();
            let mut myntra = computer.start();
            myntra.take_over(PORT).unwrap();
            myntra.keeper.set_leaving(Some(Farewell::Quit)).unwrap();
            assert!(computer.is_ours(PORT), "nobody has put it back yet");
            myntra.die();
            if has_watcher {
                assert_eq!(take_stock(&computer, 1000), Next::Finish);
            } else {
                assert_eq!(computer.start().clear_leftovers().unwrap(), done());
            }
            assert_eq!(computer.settings(), before, "{layout:?}");
            assert!(computer.record().is_none());
        }
    }
}

#[test]
fn who_stays_after_all_is_watched_over_as_before() {
    let layout = Layout::Gnome;
    for farewell in [Farewell::Quit, Farewell::Update] {
        let computer = Computer::with(layout, [untouched(layout)]);
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        myntra.keeper.set_leaving(Some(farewell)).unwrap();
        myntra.keeper.set_leaving(None).unwrap();
        myntra.die();
        assert_eq!(take_stock(&computer, 1000), Next::Reopen);
    }
}

/// As the Myntra of another user of the same Mac, which was there first.
#[test]
fn a_proxy_that_has_ended_since_does_not_come_back() {
    const THEIRS: u16 = PORT + 7;
    #[derive(Clone, Copy, PartialEq)]
    enum Ends {
        Never,
        Before,
        Halfway,
    }
    let trial = |layout: Layout, ends: Ends, steps: usize| {
        let theirs = layout.ours(&untouched(layout), THEIRS, &[]).settings;
        let computer = Computer::with(layout, [theirs.clone(), theirs.clone()]);
        computer.world().listening.insert(THEIRS);
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        if ends == Ends::Before {
            computer.world().listening.remove(&THEIRS);
        }
        let survived = myntra.survives(steps, |myntra| {
            myntra.restore().unwrap();
        });
        let is_done = computer.record().is_none();
        if ends == Ends::Halfway {
            computer.world().listening.remove(&THEIRS);
        }
        let mut again = computer.start();
        again.clear_leftovers().unwrap();
        again.restore().unwrap();
        let comes_back = ends == Ends::Never || (ends == Ends::Halfway && is_done);
        for now in computer.known_settings() {
            assert_eq!(now == theirs, comes_back, "{layout:?} after {steps}");
            assert!(comes_back || layout.ends(&now).is_empty(), "{now:?}");
        }
        assert!(computer.record().is_none());
        survived
    };
    quietly(|| {
        for layout in EVERY {
            for ends in [Ends::Never, Ends::Before, Ends::Halfway] {
                kill_at_every_step(|steps| trial(layout, ends, steps));
            }
        }
    });
}

#[test]
fn a_user_who_cut_the_proxy_off_by_hand_is_not_overruled() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout)]);
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    myntra.die();
    computer.world().places[0].1 = untouched(layout);
    let mut again = computer.start();
    again.clear_leftovers().unwrap();
    assert_eq!(computer.settings(), [untouched(layout)]);
    assert_eq!(again.keeper.inspect(), Ok(ProxyHold::ChangedByOthers));
}

/// As an older version leaves it: no record, and nobody behind the port.
fn left_by_an_older_version(layout: Layout) -> Settings {
    layout.ours(&untouched(layout), PORT, &[]).settings
}

#[test]
fn what_an_older_version_left_goes_when_nobody_listens() {
    for layout in EVERY {
        let left = left_by_an_older_version(layout);
        let computer = Computer::with(layout, [left.clone(), left.clone()]);
        let mut myntra = computer.start();
        assert_eq!(myntra.clear_leftovers().unwrap(), nothing());
        assert_eq!(computer.settings()[0], left, "somebody does listen");
        assert_eq!(computer.world().asked.get(&PORT), Some(&1), "{layout:?}");
        computer.world().listening.clear();
        assert_eq!(myntra.clear_leftovers().unwrap(), done());
        for now in computer.settings() {
            assert!(layout.ends(&now).is_empty(), "{layout:?}");
        }
        assert_eq!(myntra.clear_leftovers().unwrap(), nothing());
    }
}

#[test]
fn another_port_and_a_script_of_the_user_are_left_alone() {
    let layout = Layout::Mac;
    let mut own = left_by_an_older_version(layout);
    for name in [piece::WEB, piece::SECURE, piece::SOCKS] {
        own.get_mut(name).unwrap()["port"] = json!(8080);
    }
    own.insert(
        piece::SCRIPT.to_owned(),
        json!({"on": true, "url": "http://127.0.0.1:5000/mine.pac"}),
    );
    let computer = Computer::with(layout, [own.clone()]);
    computer.world().listening.clear();
    assert_eq!(computer.start().clear_leftovers().unwrap(), nothing());
    assert_eq!(computer.settings(), [own]);
}

#[test]
fn what_an_older_version_left_is_not_taken_for_the_users_own() {
    for layout in EVERY {
        let usual = layout.ours(&untouched(layout), USUAL_PORT, &[]).settings;
        let computer = Computer::with(layout, [left_by_an_older_version(layout), usual]);
        let mut myntra = computer.start();
        myntra.take_over(PORT).unwrap();
        myntra.restore().unwrap();
        for now in computer.settings() {
            assert!(layout.ends(&now).is_empty(), "{layout:?}");
        }
        assert_eq!(computer.world().asked.get(&PORT), None);
    }
}

#[test]
fn a_broken_record_is_as_good_as_none() {
    let layout = Layout::Gnome;
    let computer = Computer::with(layout, [left_by_an_older_version(layout)]);
    computer.world().disk = Some(b"{\"format\": 1, \"own".to_vec());
    computer.world().listening.clear();
    assert_eq!(computer.start().clear_leftovers().unwrap(), done());
    assert!(layout.ends(&computer.settings()[0]).is_empty());
    assert_eq!(computer.world().disk, None);
}

#[test]
fn a_record_that_was_lost_meanwhile_is_still_known() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, of_the_user(layout));
    let before = computer.settings();
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    computer.world().disk = None;
    myntra.restore().unwrap();
    assert_eq!(computer.settings(), before);
}

#[test]
fn a_service_that_turns_up_is_covered_and_put_back_too() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout)]);
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    assert_eq!(myntra.keeper.look_after().unwrap(), []);
    computer.add(layout, 7, of_the_user(layout)[0].clone());
    let covered = ProxyNotice::NewPlaceCovered;
    assert_eq!(myntra.keeper.look_after().unwrap(), [covered]);
    assert!(computer.is_ours(PORT));
    assert_eq!(myntra.keeper.look_after().unwrap(), []);
    myntra.restore().unwrap();
    assert_eq!(
        computer.settings(),
        [untouched(layout), of_the_user(layout)[0].clone()]
    );
}

#[test]
fn a_service_of_another_location_is_put_back_once_it_is_there() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    computer.world().out_of_reach.insert("id-1".to_owned());
    assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::Held));
    let report = myntra.restore().unwrap();
    assert_eq!(skipped(&report), [("name 1", FailureKind::NotReady)]);
    assert_eq!(myntra.keeper.inspect(), Ok(ProxyHold::NotHeld));
    computer.world().out_of_reach.clear();
    assert_eq!(myntra.keeper.look_after().unwrap(), []);
    assert_eq!(computer.settings(), [untouched(layout), untouched(layout)]);
    assert!(computer.record().is_none());
}

#[test]
fn a_service_that_is_gone_is_forgotten() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    computer.world().places.remove(1);
    assert_eq!(myntra.restore().unwrap(), done());
    assert!(computer.record().is_none());
}

#[test]
fn whoever_wants_something_else_by_now_does_not_wait_for_the_rest() {
    let layout = Layout::Mac;
    let computer = Computer::with(layout, [untouched(layout), untouched(layout)]);
    let before = computer.settings();
    let mut myntra = computer.start();
    let asked = std::cell::Cell::new(0);
    let report = myntra.keeper.take_over(PORT, &[], &|| {
        asked.set(asked.get() + 1);
        asked.get() > 1
    });
    assert_eq!(report.unwrap(), nothing());
    assert_eq!(computer.settings()[1], before[1]);
    assert_eq!(myntra.restore().unwrap(), done());
    assert_eq!(computer.settings(), before);
}

#[test]
fn taking_myntra_off_the_computer_asks_nobody() {
    let layout = Layout::Windows;
    let computer = Computer::with(layout, of_the_user(layout));
    let before = computer.settings();
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    myntra.die();
    let mut uninstaller = computer.start();
    let report = uninstaller.keeper.clear_everything(PORT).unwrap();
    assert_eq!(report, done());
    assert_eq!(computer.settings(), before);
    assert_eq!(
        computer.world().alive.len(),
        1,
        "the watcher is gone as well"
    );
    let report = uninstaller.keeper.clear_everything(PORT).unwrap();
    assert_eq!(report, nothing());
}

/// What happens around a watcher. Every Myntra it waits for lives for the next of these
/// seconds, and after the last of them one comes that goes on with the record.
struct Scene {
    computer: Computer,
    lives: VecDeque<u64>,
    answers: VecDeque<Option<Answer>>,
    can_open: bool,
    is_over: bool,
    now: u64,
    opened: usize,
    paused: Duration,
}

impl Stage for Scene {
    fn wait(&mut self, process: &Process) -> Result<(), Failure> {
        self.computer.world().alive.remove(&process.pid);
        match self.lives.pop_front() {
            Some(seconds) => self.now += seconds,
            None => drop(self.computer.start().clear_leftovers().unwrap()),
        }
        Ok(())
    }

    fn is_session_over(&mut self) -> bool {
        self.is_over
    }

    fn open_again(&mut self) -> Result<Process, Failure> {
        self.opened += 1;
        if self.can_open {
            Ok(self.computer.born())
        } else {
            Err(Failure::new(FailureKind::Other, "test.not-opened"))
        }
    }

    fn ask(&mut self) -> Option<Answer> {
        self.answers.pop_front().expect("one question too many")
    }

    fn now(&self) -> u64 {
        self.now
    }

    fn pause(&mut self, time: Duration) {
        self.paused += time;
        self.computer.world().refusing.clear();
    }
}

/// Connects, and plays the watcher of that Myntra. Gives the exit code of the watcher,
/// and whether the computer is as it was before.
fn play(
    lives: &[u64],
    answers: &[Option<Answer>],
    set: impl FnOnce(&mut Scene),
) -> (i32, bool, Scene) {
    let layout = Layout::Windows;
    let computer = Computer::with(layout, of_the_user(layout));
    let before = computer.settings();
    let mut myntra = computer.start();
    myntra.take_over(PORT).unwrap();
    let mut scene = Scene {
        computer: computer.clone(),
        lives: lives.iter().copied().collect(),
        answers: answers.iter().copied().collect(),
        can_open: true,
        is_over: false,
        now: 1000,
        opened: 0,
        paused: Duration::ZERO,
    };
    set(&mut scene);
    let mut watcher = computer.start();
    let code = watch(&mut watcher.keeper, &mut scene, myntra.me);
    assert!(scene.answers.is_empty(), "there was one question less");
    let is_back = computer.settings() == before;
    assert!(is_back || computer.is_ours(PORT), "half of it is left");
    (code, is_back, scene)
}

#[test]
fn the_watcher_opens_myntra_and_stays_until_another_takes_over() {
    let (code, is_back, scene) = play(&[500, 61, 61], &[], |_| {});
    assert_eq!((code, is_back, scene.opened), (0, false, 3));
}

#[test]
fn after_two_deaths_in_a_row_the_user_decides() {
    let online = [Some(Answer::GoOnline)];
    let (code, is_back, scene) = play(&[500, 59], &online, |_| {});
    assert_eq!((code, is_back, scene.opened), (0, true, 1));

    let again = [Some(Answer::OpenAgain), Some(Answer::GoOnline)];
    let (code, is_back, scene) = play(&[500, 2, 2], &again, |_| {});
    assert_eq!((code, is_back, scene.opened), (0, true, 2));

    let (code, is_back, _) = play(&[500, 2], &[None], |_| {});
    assert_eq!((code, is_back), (1, false), "without an answer it stays");
}

#[test]
fn a_myntra_that_cannot_be_opened_is_as_good_as_dead() {
    let online = [Some(Answer::OpenAgain), Some(Answer::GoOnline)];
    let (code, is_back, scene) = play(&[500], &online, |scene| scene.can_open = false);
    assert_eq!((code, is_back, scene.opened), (0, true, 2));
}

#[test]
fn at_the_end_of_the_session_nothing_is_opened() {
    let (code, is_back, scene) = play(&[500], &[], |scene| scene.is_over = true);
    assert_eq!((code, is_back, scene.opened), (0, true, 0));
}

#[test]
fn the_watcher_does_not_give_up_at_the_first_refusal() {
    let online = [Some(Answer::GoOnline)];
    let refuse = |scene: &mut Scene| {
        scene.computer.world().refusing.insert("id-1".to_owned());
    };
    let (code, is_back, scene) = play(&[500, 1], &online, refuse);
    assert_eq!((code, is_back), (0, true));
    assert!(scene.paused > Duration::ZERO);
}

struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % sides as u64) as usize
    }
}

/// Connecting, leaving, changing the port, crashing and being refused in any order.
/// Whatever came before, a last restore leaves the computer as it was, with one Myntra
/// and no watcher.
#[test]
fn two_hundred_things_in_a_row_end_well() {
    quietly(|| {
        for seed in 1..=40 {
            let mut dice = Dice(seed);
            let layout = EVERY[dice.roll(EVERY.len())];
            let computer = Computer::with(layout, of_the_user(layout));
            computer.world().listening.insert(PORT + 1);
            let before = computer.settings();
            let mut myntra = computer.start();
            let mut now = 1000;
            for _ in 0..200 {
                let port = PORT + dice.roll(2) as u16;
                match dice.roll(10) {
                    0..3 => drop(myntra.take_over(port)),
                    3..5 => drop(myntra.restore()),
                    5 => drop(myntra.keeper.look_after()),
                    6 => {
                        let id = format!("id-{}", dice.roll(3));
                        computer.world().refusing.insert(id);
                    }
                    7 => computer.world().refusing.clear(),
                    roll => {
                        let steps = dice.roll(25);
                        myntra.survives(steps, |myntra| {
                            if roll == 8 {
                                drop(myntra.take_over(port));
                            } else {
                                drop(myntra.restore());
                            }
                        });
                        now += dice.roll(100) as u64;
                        let was_wanted = computer.record().is_some_and(|it| it.is_wanted);
                        let settings = computer.settings();
                        let mut watcher = computer.start();
                        drop(watcher.keeper.take_stock(now));
                        watcher.die();
                        computer.end_idle_watchers();
                        if was_wanted {
                            assert_eq!(computer.settings(), settings, "seed {seed}");
                        }
                        myntra = computer.start();
                        drop(myntra.clear_leftovers());
                    }
                }
            }
            computer.world().refusing.clear();
            let _ = myntra.restore();
            assert_eq!(computer.settings(), before, "seed {seed}");
            assert!(computer.record().is_none());
            assert_eq!(computer.world().alive.len(), 1, "seed {seed}");
        }
    });
}
