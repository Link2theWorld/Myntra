//! Takes the proxy settings over and puts them back. Everything it does can end at any
//! moment, and whoever comes next goes on from the record.
//!
//! What counts throughout: while the user wants to be connected nothing is put back,
//! whatever happens, because a browser without a proxy shows the real address.

use std::collections::BTreeMap;
use std::time::{Duration, Instant};

use super::layout::{End, Layout, Ours, before_ours, fill_in, put_back};
use super::process::Process;
use super::record::{Held, Kept, Record, Shelf};
use super::system::{Change, Place, Settings, System};
use crate::api::proxy::{ProxyHold, ProxyNotice, ProxyOutcome, ProxyReport, ProxySkip};
use crate::base::{Failure, FailureKind};
use crate::wiring::Farewell;

/// Myntra's own port as long as the user has not chosen another.
pub const USUAL_PORT: u16 = 7890;

const PORT_PATIENCE: Duration = Duration::from_secs(2);
const LOCK_PATIENCE: Duration = Duration::from_secs(1);
/// A second death this soon is a program that cannot run, or a user who keeps ending it.
const SOON: u64 = 60;

/// The rest of the computer: processes and ports.
pub trait Around {
    fn me(&self) -> Process;
    fn is_alive(&mut self, process: &Process) -> bool;
    fn stop(&mut self, process: &Process);
    /// Starts one for this process, or names the one there is.
    fn watcher(&mut self) -> Option<Process>;
    fn dismiss_watcher(&mut self);
    /// Somebody takes connections at this port of 127.0.0.1 before the time is up.
    fn answers(&mut self, port: u16, patience: Duration) -> bool;
    /// Nobody listens there, over IPv4 or IPv6. False when that is not certain.
    fn is_silent(&mut self, port: u16, patience: Duration) -> bool;
}

/// What the watcher does about a Myntra that is gone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Next {
    Nothing,
    Finish,
    Reopen,
    Ask,
}

pub fn after_death(record: &Record, now: u64) -> Next {
    if !record.goes_on() {
        return Next::Finish;
    }
    if record.farewell == Some(Farewell::Update) {
        return Next::Nothing;
    }
    match record.reopened {
        Some(before) if before.abs_diff(now) < SOON => Next::Ask,
        _ => Next::Reopen,
    }
}

pub struct Keeper<S, K, A> {
    system: S,
    shelf: K,
    around: A,
    /// The record as it was last saved, for when the file is lost meanwhile.
    memory: Option<Record>,
    has_told: bool,
}

impl<S: System, K: Shelf, A: Around> Keeper<S, K, A> {
    pub fn new(system: S, shelf: K, around: A) -> Self {
        Self {
            system,
            shelf,
            around,
            memory: None,
            has_told: false,
        }
    }

    pub fn is_holding(&self) -> bool {
        self.memory.is_some()
    }

    /// `gives_way` says that somebody wants something else by now. What is already done
    /// is in the record, and the next one goes on from there.
    pub fn take_over(
        &mut self,
        port: u16,
        bypass: &[String],
        gives_way: &dyn Fn() -> bool,
    ) -> Result<ProxyReport, Failure> {
        if port == 0 {
            return Err(Failure::new(FailureKind::Invalid, "proxy.port"));
        }
        if !self.around.answers(port, PORT_PATIENCE) {
            return Err(Failure::new(FailureKind::NotReady, "proxy.port-closed"));
        }
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        let kept = self.load()?;
        let found = match kept {
            Kept::Record(record) if self.is_somebody_elses(&record) => {
                return Err(Failure::new(FailureKind::Busy, "proxy.in-use"));
            }
            Kept::Record(record) => Some(record),
            Kept::Nothing | Kept::Unreadable => None,
        };
        let me = self.around.me();
        let mut record = found.clone().unwrap_or_else(|| Record::new(me));
        record.expect_halfway_back();
        record.port = port;
        record.bypass = bypass.to_vec();
        let places = self.system.places()?;
        if places.is_empty() {
            return Err(Failure::new(FailureKind::Other, "proxy.no-places"));
        }

        let mut tally = Tally::default();
        let mut changes = Vec::new();
        for place in places {
            match self.system.read(&place) {
                Ok(Some(now)) => {
                    let then = self.note(&mut record, &place, &now, &mut tally);
                    changes.push(Change { place, now, then });
                }
                Ok(None) => record.held.retain(|held| held.place.id != place.id),
                Err(failure) => tally.miss(&place, failure),
            }
        }
        record.owner = me;
        record.is_wanted = true;
        record.farewell = None;
        record.is_complete &= changes.iter().all(|change| change.now == change.then);
        self.hand_watcher_over(&mut record);
        if found.as_ref() != Some(&record)
            && let Err(failure) = self.save(&record)
        {
            if found.is_none() {
                self.around.dismiss_watcher();
            }
            return Err(failure);
        }
        self.memory = Some(record.clone());

        let mut covered = Vec::new();
        let mut is_written = false;
        let outcomes = self.change_all(&changes, gives_way);
        if outcomes.len() < changes.len() {
            return Ok(nothing());
        }
        for (Change { place, .. }, outcome) in changes.iter().zip(outcomes) {
            match outcome {
                Ok(written) => {
                    is_written |= written;
                    covered.push(place);
                }
                Err(failure) => tally.miss(place, failure),
            }
        }
        if covered.iter().all(|place| place.is_copy) {
            let failure = tally.first.take();
            if let Some(before) = found.filter(Record::goes_on) {
                self.stay_with(&before, record);
            } else if let Err(failure) = self.go_back(record, Duration::from_secs(2)) {
                log::error!("a take-over that failed cannot be undone: {failure}");
            }
            return Err(failure.unwrap_or_else(|| {
                // Every place went away in between.
                Failure::new(FailureKind::Other, "proxy.no-places")
            }));
        }
        for held in &mut record.held {
            if covered.iter().any(|place| place.id == held.place.id) {
                held.ours.drain(..held.ours.len() - 1);
            }
        }
        // Who was ended on the way here may not have come to it.
        if is_written || found.is_some_and(|found| !found.is_complete) {
            self.finish();
        }
        record.is_complete = true;
        if self.memory.as_ref() != Some(&record) {
            self.save_if_possible(&record);
        }
        self.has_told = false;
        for place in covered.into_iter().filter(|place| place.is_unsure) {
            tally.skip(place, FailureKind::Unsupported, None);
        }
        Ok(tally.report())
    }

    pub fn restore(&mut self, limit: Duration) -> Result<ProxyReport, Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        match self.load()? {
            Kept::Record(record) if !self.is_somebody_elses(&record) => self.go_back(record, limit),
            _ => Ok(nothing()),
        }
    }

    pub fn inspect(&mut self) -> Result<ProxyHold, Failure> {
        let record = match self.load()? {
            Kept::Record(record) if !self.is_somebody_elses(&record) => record,
            _ => return Ok(ProxyHold::NotHeld),
        };
        let mut standing = Standing::default();
        for place in self.system.places()? {
            if let Some(held) = record.held_at(&place.id)
                && let Some(now) = self.system.read(&place)?
            {
                standing.add(&now, held, record.is_complete);
            }
        }
        Ok(match standing {
            Standing { foreign: 1.., .. } if record.is_wanted => ProxyHold::ChangedByOthers,
            Standing { ours: 0, .. } if !record.is_wanted => ProxyHold::NotHeld,
            _ => ProxyHold::Held,
        })
    }

    /// When Myntra starts. A connection that somebody cut off is taken up again and
    /// stays blocked until then; everything else that is left over goes.
    pub fn clear_leftovers(&mut self, port: u16, limit: Duration) -> Result<ProxyReport, Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        match self.load()? {
            Kept::Record(record) if self.is_somebody_elses(&record) => Ok(nothing()),
            Kept::Record(record) if record.goes_on() => self.take_up(record),
            Kept::Record(record) => self.go_back(record, limit),
            Kept::Nothing => self.clear_unrecorded(port),
            Kept::Unreadable => {
                let report = self.clear_unrecorded(port)?;
                self.shelf.clear()?;
                Ok(report)
            }
        }
    }

    /// Before Myntra is taken off the computer. Nobody is asked what they want any more.
    pub fn clear_everything(&mut self, port: u16) -> Result<ProxyReport, Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        let kept = self.load()?;
        let recorded = match kept {
            Kept::Record(record) => {
                if let Some(watcher) = record.watcher {
                    self.around.stop(&watcher);
                }
                self.go_back(record, Duration::from_secs(10))?
            }
            _ => nothing(),
        };
        let unrecorded = self.clear_unrecorded(port)?;
        if self.shelf.load()? == Kept::Unreadable {
            self.shelf.clear()?;
        }
        Ok(joined(recorded, unrecorded))
    }

    /// Something has changed the settings of the system, maybe ourselves.
    pub fn look_after(&mut self) -> Result<Vec<ProxyNotice>, Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        let mut record = match self.load()? {
            Kept::Record(record) if record.owner == self.around.me() => record,
            _ => return Ok(Vec::new()),
        };
        if !record.is_wanted {
            // What was out of reach may have come back.
            self.go_back(record, Duration::from_secs(2))?;
            return Ok(Vec::new());
        }
        let mut notices = Vec::new();
        let mut standing = Standing::default();
        for place in self.system.places()? {
            let Some(now) = self.system.read(&place)? else {
                continue;
            };
            if let Some(held) = record.held_at(&place.id) {
                standing.add(&now, held, record.is_complete);
                continue;
            }
            let then = self.note(&mut record, &place, &now, &mut Tally::default());
            record.is_complete = false;
            self.save(&record)?;
            self.memory = Some(record.clone());
            match self.change(Change { place, now, then }) {
                Ok(_) => {
                    self.finish();
                    notices.push(ProxyNotice::NewPlaceCovered);
                }
                Err(failure) => log::error!("a new place stays without the proxy: {failure}"),
            }
            record.is_complete = true;
            self.save_if_possible(&record);
        }
        if standing.foreign > 0 && !self.has_told {
            notices.push(ProxyNotice::ChangedByOthers);
        }
        self.has_told = standing.foreign > 0;
        Ok(notices)
    }

    /// For whoever finds the record if Myntra does not get to the end of it. None when it
    /// stays after all.
    pub fn set_leaving(&mut self, farewell: Option<Farewell>) -> Result<(), Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        if let Kept::Record(mut record) = self.load()?
            && record.owner == self.around.me()
            && record.is_wanted
            && record.farewell != farewell
        {
            record.farewell = farewell;
            self.save(&record)?;
            self.memory = Some(record);
        }
        Ok(())
    }

    /// Somebody is about to replace the program, and no copy of it may run.
    pub fn stand_down(&mut self) -> Result<(), Failure> {
        let _lock = self.shelf.lock(LOCK_PATIENCE)?;
        if let Kept::Record(mut record) = self.load()? {
            if let Some(watcher) = record.watcher.take() {
                self.around.stop(&watcher);
            }
            self.around.dismiss_watcher();
            if record.goes_on() {
                record.farewell = Some(Farewell::Update);
            }
            self.save(&record)?;
        }
        Ok(())
    }

    /// For the watcher, when the Myntra it looks at is gone.
    pub fn take_stock(&mut self, now: u64) -> Result<Next, Failure> {
        let _lock = self.shelf.lock(Duration::from_secs(10))?;
        let mut record = match self.load()? {
            Kept::Record(record) if !self.is_somebody_elses(&record) => record,
            _ => return Ok(Next::Nothing),
        };
        let next = after_death(&record, now);
        match next {
            Next::Nothing | Next::Ask => {}
            Next::Finish => self.go_all_the_way_back(record)?,
            Next::Reopen => {
                record.reopened = Some(now);
                self.save(&record)?;
            }
        }
        Ok(next)
    }

    /// The user was asked, and would rather go online without Myntra.
    pub fn let_go(&mut self) -> Result<(), Failure> {
        let _lock = self.shelf.lock(Duration::from_secs(10))?;
        if let Kept::Record(record) = self.load()?
            && !self.is_somebody_elses(&record)
        {
            self.go_all_the_way_back(record)?;
        }
        Ok(())
    }

    /// The user was asked, and wants it once more.
    pub fn try_again(&mut self, now: u64) -> Result<bool, Failure> {
        let _lock = self.shelf.lock(Duration::from_secs(10))?;
        match self.load()? {
            Kept::Record(mut record) if !self.is_somebody_elses(&record) => {
                record.reopened = Some(now);
                self.save(&record)?;
                Ok(true)
            }
            _ => Ok(false),
        }
    }

    fn load(&mut self) -> Result<Kept, Failure> {
        Ok(match (self.shelf.load()?, &self.memory) {
            (Kept::Nothing | Kept::Unreadable, Some(memory)) => Kept::Record(memory.clone()),
            (kept, _) => kept,
        })
    }

    fn save(&mut self, record: &Record) -> Result<(), Failure> {
        self.shelf.save(record)
    }

    fn save_if_possible(&mut self, record: &Record) {
        if let Err(failure) = self.save(record) {
            log::error!("the record is out of date: {failure}");
        }
        self.memory = Some(record.clone());
    }

    fn finish(&mut self) {
        if let Err(failure) = self.system.finish() {
            log::warn!("running programs do not know of the change: {failure}");
        }
    }

    fn is_somebody_elses(&mut self, record: &Record) -> bool {
        record.owner != self.around.me() && self.around.is_alive(&record.owner)
    }

    fn hand_watcher_over(&mut self, record: &mut Record) {
        let watcher = self.around.watcher();
        if let Some(old) = record.watcher.filter(|old| Some(*old) != watcher) {
            self.around.stop(&old);
        }
        record.watcher = watcher;
    }

    /// Writes down what the place was before and what it is going to be.
    fn note(
        &mut self,
        record: &mut Record,
        place: &Place,
        now: &Settings,
        tally: &mut Tally,
    ) -> Settings {
        let port = record.port;
        let Ours { settings, dropped } = place.layout.ours(now, port, &record.bypass);
        tally.drop_entries(dropped);
        let known = record
            .held
            .iter_mut()
            .find(|held| held.place.id == place.id);
        if let Some(held) = known {
            held.before = before_ours(now, &held.ours, &held.before);
            held.place = place.clone();
            held.expect(settings.clone());
        } else {
            let is_old = |end| [port, USUAL_PORT].contains(&end);
            // Somebody does listen at the first, and it is the Core.
            let mut known = BTreeMap::from([(port, true)]);
            let old = self.dead_ends(place.layout, now, is_old, Duration::ZERO, &mut known);
            record.held.push(Held {
                place: place.clone(),
                before: place.layout.without(now, &old),
                ours: vec![settings.clone()],
            });
        }
        settings
    }

    /// The pieces that lead to a port of this computer where nobody listens. `known` has
    /// each port that was asked about.
    fn dead_ends(
        &mut self,
        layout: Layout,
        now: &Settings,
        concerns: impl Fn(u16) -> bool,
        patience: Duration,
        known: &mut BTreeMap<u16, bool>,
    ) -> Vec<&'static str> {
        let mut is_dead = |port: u16| {
            let silent = || self.around.is_silent(port, patience);
            *known.entry(port).or_insert_with(silent)
        };
        layout
            .ends(now)
            .into_iter()
            .filter(|(_, end)| match *end {
                End::Proxy(port) => concerns(port) && is_dead(port),
                End::Script(port) => is_dead(port),
            })
            .map(|(name, _)| name)
            .collect()
    }

    /// What was there before may lead to a program that has ended since, such as the
    /// Myntra of somebody else on a Mac, and would take every page away.
    fn forget_dead_ends(&mut self, record: &mut Record) -> bool {
        let mut known = BTreeMap::new();
        let mut is_any = false;
        for held in &mut record.held {
            let layout = held.place.layout;
            let dead = self.dead_ends(layout, &held.before, |_| true, Duration::ZERO, &mut known);
            if !dead.is_empty() {
                let then = layout.without(&held.before, &dead);
                // Somebody may have begun to put it back while it was still good.
                held.ours
                    .insert(0, std::mem::replace(&mut held.before, then));
                is_any = true;
            }
        }
        is_any
    }

    /// A change that failed while the user is connected. What was there before it leads
    /// to Myntra as well, so nothing is put back, and the next change goes on from it.
    fn stay_with(&mut self, before: &Record, mut record: Record) {
        record.port = before.port;
        record.bypass.clone_from(&before.bypass);
        record.is_complete = before.is_complete;
        for held in &mut record.held {
            if let Some(ours) = before
                .held_at(&held.place.id)
                .and_then(|held| held.ours.last())
            {
                held.expect(ours.clone());
            }
        }
        self.finish();
        self.save_if_possible(&record);
    }

    /// Whether anything had to be written. What the system says afterwards is what
    /// counts, and a change that got lost is made once more.
    fn change(&mut self, change: Change) -> Result<bool, Failure> {
        let Change {
            place,
            mut now,
            then,
        } = change;
        for attempt in 0..3 {
            if now == then {
                return Ok(attempt > 0);
            }
            if attempt == 2 {
                break;
            }
            self.system.write(&place, &now, &then)?;
            now = self.look_again(&place)?;
        }
        Err(Failure::new(FailureKind::Other, "proxy.not-taken"))
    }

    fn look_again(&mut self, place: &Place) -> Result<Settings, Failure> {
        let gone = || Failure::new(FailureKind::NotReady, "proxy.place-gone");
        self.system.read(place)?.ok_or_else(gone)
    }

    /// The first is the place in use, and does not wait for the others. Gives fewer
    /// answers than there are changes when it is over before all of them had their turn.
    fn change_all(
        &mut self,
        changes: &[Change],
        is_over: &dyn Fn() -> bool,
    ) -> Vec<Result<bool, Failure>> {
        let Some((first, others)) = changes.split_first() else {
            return Vec::new();
        };
        if is_over() {
            return Vec::new();
        }
        let mut outcomes = vec![self.change(first.clone())];
        if is_over() {
            return outcomes;
        }
        let needed = others.iter().filter(|change| change.now != change.then);
        let needed: Vec<_> = needed.cloned().collect();
        let mut written = self.system.write_all(&needed).into_iter();
        for change in others {
            outcomes.push(if change.now == change.then {
                Ok(false)
            } else {
                let lost = || Err(Failure::closed("proxy.lost"));
                written.next().unwrap_or_else(lost).and_then(|()| {
                    let now = self.look_again(&change.place)?;
                    let change = change.clone();
                    self.change(Change { now, ..change }).map(|_| true)
                })
            });
        }
        outcomes
    }

    /// For the watcher, after which nobody tries again.
    fn go_all_the_way_back(&mut self, record: Record) -> Result<(), Failure> {
        self.go_back(record, Duration::from_secs(10))?;
        if self.is_holding() {
            return Err(Failure::new(FailureKind::Busy, "proxy.left-over"));
        }
        Ok(())
    }

    fn go_back(&mut self, mut record: Record, limit: Duration) -> Result<ProxyReport, Failure> {
        let end = Instant::now() + limit;
        self.system.hurry(Some(end));
        let report = self.go_back_until(&mut record, end);
        self.system.hurry(None);
        report
    }

    fn go_back_until(&mut self, record: &mut Record, end: Instant) -> Result<ProxyReport, Failure> {
        // Another process has begun with it, and may not have told anybody.
        let is_taken_up = self.memory.is_none();
        let has_dead_ends = self.forget_dead_ends(record);
        record.expect_halfway_back();
        if record.is_wanted || has_dead_ends {
            record.is_wanted = false;
            record.farewell = None;
            self.save_if_possible(record);
        }
        let order: Vec<String> = match self.system.places() {
            Ok(places) => places.into_iter().map(|place| place.id).collect(),
            Err(_) => Vec::new(),
        };
        let mut held = std::mem::take(&mut record.held);
        held.sort_by_key(|held| {
            let at = order.iter().position(|id| *id == held.place.id);
            at.unwrap_or(usize::MAX)
        });
        let count = held.len();
        let mut tally = Tally::default();
        let mut is_written = is_taken_up;
        let mut failed = Vec::new();
        let (mut there, mut changes) = (Vec::new(), Vec::new());
        for held in held {
            match self.system.read(&held.place) {
                Ok(Some(now)) => {
                    let back = put_back(held.place.layout, &now, &held.ours, &held.before);
                    if back.is_changed {
                        tally.skip(&held.place, FailureKind::Busy, None);
                    }
                    changes.push(Change {
                        place: held.place.clone(),
                        now,
                        then: back.then,
                    });
                    there.push(held);
                }
                Ok(None) => {}
                Err(failure) => failed.push((held, failure)),
            }
        }
        let outcomes = self.change_all(&changes, &|| Instant::now() >= end);
        let late = || Err(Failure::new(FailureKind::TimedOut, "proxy.timed-out"));
        let outcomes = outcomes.into_iter().chain(std::iter::repeat_with(late));
        for (held, outcome) in there.into_iter().zip(outcomes) {
            match outcome {
                Ok(written) => is_written |= written,
                Err(failure) => failed.push((held, failure)),
            }
        }
        for (held, failure) in failed {
            log::warn!("{} is not put back: {failure}", held.place.layout.name());
            tally.miss(&held.place, failure);
            record.held.push(held);
        }
        if is_written {
            self.finish();
        }
        // A watcher that stays goes on with what is left once this process is gone.
        if record.held.is_empty() {
            self.memory = None;
            self.shelf.clear()?;
            self.around.dismiss_watcher();
        } else {
            self.save_if_possible(record);
            if record.held.len() == count
                && let Some(failure) = tally.first
            {
                return Err(failure);
            }
        }
        Ok(tally.report())
    }

    /// The connection is to go on, and until it does nothing gets out around it.
    fn take_up(&mut self, mut record: Record) -> Result<ProxyReport, Failure> {
        record.owner = self.around.me();
        record.farewell = None;
        self.hand_watcher_over(&mut record);
        self.save(&record)?;
        self.memory = Some(record.clone());
        self.has_told = false;
        if record.is_complete {
            return Ok(nothing());
        }
        let mut changes = Vec::new();
        for held in &record.held {
            match self.system.read(&held.place) {
                Ok(Some(now)) => {
                    let ours = &held.ours[held.ours.len() - 1];
                    let then = fill_in(&now, &held.before, ours);
                    let place = held.place.clone();
                    changes.push(Change { place, now, then });
                }
                Ok(None) => {}
                Err(failure) => log::error!("a place stays without the proxy: {failure}"),
            }
        }
        for failure in self
            .change_all(&changes, &|| false)
            .into_iter()
            .filter_map(Result::err)
        {
            log::error!("a place stays without the proxy: {failure}");
        }
        self.finish();
        record.is_complete = true;
        self.save_if_possible(&record);
        Ok(nothing())
    }

    fn clear_unrecorded(&mut self, port: u16) -> Result<ProxyReport, Failure> {
        let mut tally = Tally::default();
        let mut known = BTreeMap::new();
        let (mut count, mut is_written) = (0, false);
        for place in self.system.places()? {
            let cleared = self.system.read(&place).and_then(|now| {
                let Some(now) = now else { return Ok(false) };
                // A program that was just ended takes a moment to let go of its port.
                let is_old = |end| end == port;
                let old = self.dead_ends(place.layout, &now, is_old, PORT_PATIENCE, &mut known);
                let then = place.layout.without(&now, &old);
                let place = place.clone();
                self.change(Change { place, now, then })
            });
            match cleared {
                Ok(written) => {
                    count += usize::from(written);
                    is_written |= written;
                }
                Err(failure) => tally.miss(&place, failure),
            }
        }
        if is_written {
            self.finish();
        }
        match tally.first.take() {
            Some(failure) if count == 0 => Err(failure),
            None if count == 0 => Ok(nothing()),
            _ => Ok(tally.report()),
        }
    }
}

/// What goes into the report, and the first thing that went wrong in full.
#[derive(Default)]
struct Tally {
    skipped: Vec<ProxySkip>,
    dropped: Vec<String>,
    first: Option<Failure>,
}

impl Tally {
    fn skip(&mut self, place: &Place, reason: FailureKind, os_code: Option<i32>) {
        self.skipped.push(ProxySkip {
            place: place.name.clone(),
            reason,
            os_code,
        });
    }

    fn miss(&mut self, place: &Place, failure: Failure) {
        self.skip(place, failure.kind, failure.os_code);
        self.first.get_or_insert(failure);
    }

    fn drop_entries(&mut self, entries: Vec<String>) {
        for entry in entries {
            if !self.dropped.contains(&entry) {
                self.dropped.push(entry);
            }
        }
    }

    fn report(self) -> ProxyReport {
        ProxyReport {
            outcome: if self.skipped.is_empty() {
                ProxyOutcome::Done
            } else {
                ProxyOutcome::Partly
            },
            skipped: self.skipped,
            dropped_bypass: self.dropped,
        }
    }
}

pub fn nothing() -> ProxyReport {
    ProxyReport {
        outcome: ProxyOutcome::NothingToDo,
        skipped: Vec::new(),
        dropped_bypass: Vec::new(),
    }
}

fn joined(one: ProxyReport, mut other: ProxyReport) -> ProxyReport {
    if one.outcome == ProxyOutcome::NothingToDo {
        return other;
    }
    other.outcome = if one.skipped.is_empty() && other.skipped.is_empty() {
        ProxyOutcome::Done
    } else {
        ProxyOutcome::Partly
    };
    other.skipped.splice(0..0, one.skipped);
    other
}

/// How the pieces that Myntra wrote are doing.
#[derive(Default)]
struct Standing {
    ours: usize,
    foreign: usize,
}

impl Standing {
    fn add(&mut self, now: &Settings, held: &Held, is_complete: bool) {
        for (name, value) in now {
            let is_before = held.before.get(name) == Some(value);
            if held.ours.iter().any(|ours| ours.get(name) == Some(value)) {
                self.ours += usize::from(!is_before);
            } else if is_complete || !is_before {
                self.foreign += 1;
            }
        }
    }
}
