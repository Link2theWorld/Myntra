//! Which hotkeys are ours, and the least that has to change when others are wanted.

use std::fmt::Debug;

use super::keys::{self, Key};
use crate::api::common::{Failure, Runs};
use crate::api::shortcuts::{Shortcut, ShortcutModifier, ShortcutProblem, ShortcutResult};

/// Windows leaves the numbers up to 0xbfff to programs, and needs some of them itself.
const LAST_NUMBER: u32 = 0x7fff;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Modifiers {
    pub control: bool,
    pub alt: bool,
    pub shift: bool,
    pub meta: bool,
}

impl Modifiers {
    pub fn of(modifiers: &[ShortcutModifier]) -> Self {
        let has = |modifier| modifiers.contains(&modifier);
        Self {
            control: has(ShortcutModifier::Control),
            alt: has(ShortcutModifier::Alt),
            shift: has(ShortcutModifier::Shift),
            meta: has(ShortcutModifier::Meta),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Refusal {
    pub problem: ShortcutProblem,
    pub os_code: Option<i32>,
}

impl From<ShortcutProblem> for Refusal {
    fn from(problem: ShortcutProblem) -> Self {
        Self {
            problem,
            os_code: None,
        }
    }
}

/// A system where a program takes its hotkeys one by one.
pub trait System {
    type Code: Copy + Debug + PartialEq;

    /// What the keys are to the system right now, which another keyboard layout can
    /// change. `None` where there is no such key.
    fn code(&self, key: &Key, modifiers: Modifiers) -> Option<Self::Code>;

    fn register(&mut self, number: u32, code: Self::Code) -> Result<(), Refusal>;

    fn unregister(&mut self, number: u32) -> Result<(), Failure>;

    /// Why it is better not chosen, though it may well be accepted.
    fn objection(&self, key: &Key, modifiers: Modifiers) -> Option<ShortcutProblem>;
}

struct Held<Code> {
    /// Never that of an earlier one, so that a press that comes late means nothing.
    number: u32,
    code: Code,
    id: String,
    runs: Runs,
    /// The system would not let go of it.
    is_over: bool,
}

pub struct Board<S: System> {
    pub system: S,
    wanted: Vec<Shortcut>,
    held: Vec<Held<S::Code>>,
    last_number: u32,
}

impl<S: System> Board<S> {
    pub fn new(system: S) -> Self {
        Self {
            system,
            wanted: Vec::new(),
            held: Vec::new(),
            last_number: 0,
        }
    }

    #[cfg(windows)]
    pub fn wanted(&self) -> impl Iterator<Item = (&'static Key, Modifiers)> {
        self.wanted.iter().filter_map(|shortcut| {
            let modifiers = Modifiers::of(&shortcut.modifiers);
            let key = keys::find(shortcut.usb_key)?;
            (modifiers != Modifiers::default()).then_some((key, modifiers))
        })
    }

    #[cfg(windows)]
    pub fn code_of(&self, number: u32) -> Option<S::Code> {
        let found = self.held.iter().find(|held| held.number == number)?;
        Some(found.code)
    }

    #[cfg(windows)]
    pub fn press_of(&self, code: S::Code) -> Option<(String, Runs)> {
        let held = self.held.iter().find(|held| held.code == code)?;
        self.press(held.number)
    }

    pub fn apply(&mut self, wanted: Vec<Shortcut>) -> Vec<ShortcutResult> {
        self.wanted = wanted;
        self.settle()
    }

    /// Also for when the same keys have become others to the system, and it tries
    /// again what was refused.
    pub fn settle(&mut self) -> Vec<ShortcutResult> {
        let plan = self.plan();
        for held in &mut self.held {
            let stays = self.wanted.iter().zip(&plan).find(|(shortcut, code)| {
                !held.is_over && shortcut.id == held.id && **code == Ok(held.code)
            });
            match stays {
                Some((shortcut, _)) => held.runs = shortcut.runs,
                None => held.is_over = true,
            }
        }
        // All that goes before anything comes: two of them may have changed places.
        let system = &mut self.system;
        self.held
            .retain(|held| !held.is_over || !let_go(system, held.number, &held.id));
        let wanted = std::mem::take(&mut self.wanted);
        let results = wanted
            .iter()
            .zip(plan)
            .map(|(shortcut, code)| {
                let refusal = code.and_then(|code| self.hold(shortcut, code)).err();
                if let Some(refusal) = refusal {
                    log::info!("{} is not registered: {refusal:?}", shortcut.id);
                }
                ShortcutResult {
                    id: shortcut.id.clone(),
                    problem: refusal.map(|refusal| refusal.problem),
                    os_code: refusal.and_then(|refusal| refusal.os_code),
                    shown_as: None,
                }
            })
            .collect();
        self.wanted = wanted;
        results
    }

    fn plan(&self) -> Vec<Result<S::Code, Refusal>> {
        let mut plan = Vec::with_capacity(self.wanted.len());
        for shortcut in &self.wanted {
            let code = self.code(shortcut).map(|(_, _, code)| code);
            let is_second = code.is_ok() && plan.contains(&code);
            plan.push(if is_second {
                Err(ShortcutProblem::Other.into())
            } else {
                code
            });
        }
        plan
    }

    fn code(&self, shortcut: &Shortcut) -> Result<(&'static Key, Modifiers, S::Code), Refusal> {
        let modifiers = Modifiers::of(&shortcut.modifiers);
        if modifiers == Modifiers::default() {
            return Err(ShortcutProblem::NeedsModifier.into());
        }
        keys::find(shortcut.usb_key)
            .and_then(|key| Some((key, modifiers, self.system.code(key, modifiers)?)))
            .ok_or(ShortcutProblem::KeyNotUsable.into())
    }

    fn hold(&mut self, shortcut: &Shortcut, code: S::Code) -> Result<(), Refusal> {
        if self.holds(code) {
            return Ok(());
        }
        let number = self.next_number();
        self.system.register(number, code)?;
        self.held.push(Held {
            number,
            code,
            id: shortcut.id.clone(),
            runs: shortcut.runs,
            is_over: false,
        });
        Ok(())
    }

    fn holds(&self, code: S::Code) -> bool {
        self.held
            .iter()
            .any(|held| !held.is_over && held.code == code)
    }

    fn next_number(&mut self) -> u32 {
        loop {
            self.last_number = self.last_number % LAST_NUMBER + 1;
            let is_taken = |held: &Held<S::Code>| held.number == self.last_number;
            if !self.held.iter().any(is_taken) {
                return self.last_number;
            }
        }
    }

    /// Takes it for a moment, unless it is ours already.
    pub fn check(&mut self, candidate: &Shortcut) -> Option<ShortcutProblem> {
        let (key, modifiers, code) = match self.code(candidate) {
            Ok(found) => found,
            Err(refusal) => return Some(refusal.problem),
        };
        if let Some(problem) = self.system.objection(key, modifiers) {
            return Some(problem);
        }
        if self.holds(code) {
            return None;
        }
        let number = self.next_number();
        if let Err(refusal) = self.system.register(number, code) {
            return Some(refusal.problem);
        }
        if !let_go(&mut self.system, number, &candidate.id) {
            self.held.push(Held {
                number,
                code,
                id: candidate.id.clone(),
                runs: candidate.runs,
                is_over: true,
            });
        }
        None
    }

    pub fn press(&self, number: u32) -> Option<(String, Runs)> {
        self.held
            .iter()
            .find(|held| held.number == number && !held.is_over)
            .map(|held| (held.id.clone(), held.runs))
    }
}

fn let_go(system: &mut impl System, number: u32, id: &str) -> bool {
    match system.unregister(number) {
        Ok(()) => true,
        Err(failure) => {
            log::warn!("{id} is still registered: {failure}");
            false
        }
    }
}

/// What a keyboard layout types with a key, as it is printed on the key.
pub fn label(typed: &str) -> Option<String> {
    let mut signs = typed
        .chars()
        .filter(|sign| !sign.is_whitespace() && !sign.is_control());
    let sign = signs.next()?;
    let mut upper = sign.to_uppercase();
    Some(match (upper.next(), upper.next()) {
        (Some(upper), None) => upper.to_string(),
        _ => sign.to_string(),
    })
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;

    use super::*;
    use crate::base::FailureKind;

    const V: u32 = 0x0007_0019;
    const S_KEY: u32 = 0x0007_0016;
    const P: u32 = 0x0007_0013;
    const F21: u32 = 0x0007_0070;

    type Code = (u16, Modifiers);

    #[derive(Default)]
    struct Pretended {
        registered: HashMap<u32, Code>,
        /// By others.
        taken: Vec<u16>,
        stuck: Vec<u32>,
        calls: Vec<String>,
        /// As another layout does.
        moves: HashMap<u16, u16>,
    }

    impl System for Pretended {
        type Code = Code;

        fn code(&self, key: &Key, modifiers: Modifiers) -> Option<Code> {
            let scan = *self.moves.get(&key.scan).unwrap_or(&key.scan);
            (key.usb != F21).then_some((scan, modifiers))
        }

        fn register(&mut self, number: u32, code: Code) -> Result<(), Refusal> {
            self.calls.push(format!("+{number}"));
            if self.taken.contains(&code.0) || self.registered.values().any(|held| *held == code) {
                return Err(Refusal {
                    problem: ShortcutProblem::TakenByApp,
                    os_code: Some(1409),
                });
            }
            self.registered.insert(number, code);
            Ok(())
        }

        fn unregister(&mut self, number: u32) -> Result<(), Failure> {
            self.calls.push(format!("-{number}"));
            if self.stuck.contains(&number) {
                return Err(Failure::new(FailureKind::Other, "test.stuck"));
            }
            self.registered.remove(&number);
            Ok(())
        }

        fn objection(&self, key: &Key, _: Modifiers) -> Option<ShortcutProblem> {
            (key.name == "F12").then_some(ShortcutProblem::KeyNotUsable)
        }
    }

    impl Board<Pretended> {
        fn calls(&mut self) -> String {
            std::mem::take(&mut self.system.calls).join(" ")
        }
    }

    fn board() -> Board<Pretended> {
        Board::new(Pretended::default())
    }

    fn shortcut(id: &str, usb_key: u32) -> Shortcut {
        Shortcut {
            id: id.to_owned(),
            usb_key,
            modifiers: vec![ShortcutModifier::Control, ShortcutModifier::Alt],
            description: String::new(),
            runs: Runs::NotifyOnly,
        }
    }

    fn problems(results: &[ShortcutResult]) -> Vec<Option<ShortcutProblem>> {
        results.iter().map(|result| result.problem).collect()
    }

    #[test]
    fn only_what_changed_is_touched() {
        let mut board = board();
        let results = board.apply(vec![shortcut("view", V), shortcut("start", S_KEY)]);
        assert_eq!(problems(&results), [None, None]);
        assert_eq!(board.calls(), "+1 +2");

        board.apply(vec![shortcut("view", V), shortcut("start", P)]);
        assert_eq!(board.calls(), "-2 +3");
        board.apply(vec![shortcut("start", P), shortcut("view", V)]);
        assert_eq!(board.calls(), "");
        board.apply(Vec::new());
        assert_eq!(board.calls(), "-1 -3");
        assert!(board.system.registered.is_empty());
    }

    #[test]
    fn two_can_change_places() {
        let mut board = board();
        board.apply(vec![shortcut("view", V), shortcut("start", S_KEY)]);
        let results = board.apply(vec![shortcut("view", S_KEY), shortcut("start", V)]);
        assert_eq!(problems(&results), [None, None]);
        assert_eq!(board.press(3), Some(("view".into(), Runs::NotifyOnly)));
        assert_eq!(board.press(4), Some(("start".into(), Runs::NotifyOnly)));
    }

    #[test]
    fn a_press_that_comes_late_does_not_mean_something_new() {
        let mut board = board();
        board.apply(vec![shortcut("view", V)]);
        board.apply(vec![shortcut("start", V)]);
        assert_eq!(board.press(1), None);
        assert_eq!(board.press(2), Some(("start".into(), Runs::NotifyOnly)));
    }

    #[test]
    fn what_it_runs_can_change_while_it_stays() {
        let mut board = board();
        board.apply(vec![shortcut("view", V)]);
        let mut view = shortcut("view", V);
        view.runs = Runs::ToggleWindow;
        view.description = "anything".into();
        board.apply(vec![view]);
        assert_eq!(board.calls(), "+1");
        assert_eq!(board.press(1), Some(("view".into(), Runs::ToggleWindow)));
    }

    #[test]
    fn one_that_will_not_go_stops_nobody_and_is_asked_again() {
        let mut board = board();
        board.apply(vec![shortcut("view", V), shortcut("start", S_KEY)]);
        board.system.stuck.push(1);
        let results = board.apply(vec![shortcut("view", P)]);
        assert_eq!(problems(&results), [None]);
        assert_eq!(board.calls(), "+1 +2 -1 -2 +3");
        assert_eq!(board.press(1), None);

        board.system.stuck.clear();
        board.apply(vec![shortcut("view", P)]);
        assert_eq!(board.calls(), "-1");
        board.apply(vec![shortcut("view", P)]);
        assert_eq!(board.calls(), "");
    }

    #[test]
    fn a_refused_one_leaves_the_others_alone_and_is_tried_again() {
        let mut board = board();
        board.system.taken.push(0x2f);
        let wanted = vec![shortcut("view", V), shortcut("start", S_KEY)];
        let results = board.apply(wanted.clone());
        assert_eq!(
            problems(&results),
            [Some(ShortcutProblem::TakenByApp), None]
        );
        assert_eq!(results[0].os_code, Some(1409));
        assert_eq!(board.press(1), None);

        board.system.taken.clear();
        assert_eq!(problems(&board.apply(wanted)), [None, None]);
        assert_eq!(board.calls(), "+1 +2 +3");
    }

    #[test]
    fn a_key_or_a_modifier_that_is_missing_is_said_without_asking_the_system() {
        let mut board = board();
        let mut bare = shortcut("bare", V);
        bare.modifiers.clear();
        let results = board.apply(vec![
            bare.clone(),
            shortcut("none", 0x0007_ffff),
            shortcut("elsewhere", F21),
            shortcut("view", V),
            shortcut("twice", V),
        ]);
        assert_eq!(
            problems(&results),
            [
                Some(ShortcutProblem::NeedsModifier),
                Some(ShortcutProblem::KeyNotUsable),
                Some(ShortcutProblem::KeyNotUsable),
                None,
                Some(ShortcutProblem::Other),
            ]
        );
        assert_eq!(board.calls(), "+1");
        assert_eq!(board.check(&bare), Some(ShortcutProblem::NeedsModifier));
    }

    #[test]
    fn another_layout_moves_only_the_keys_it_moves() {
        let mut board = board();
        board.apply(vec![shortcut("view", V), shortcut("start", S_KEY)]);
        board.calls();
        board.system.moves.insert(0x1f, 0x7f);
        assert_eq!(problems(&board.settle()), [None, None]);
        assert_eq!(board.calls(), "-2 +3");
        assert_eq!(board.press(3), Some(("start".into(), Runs::NotifyOnly)));
    }

    #[test]
    fn a_look_leaves_nothing_behind() {
        let mut board = board();
        board.system.taken.push(0x19);
        board.apply(vec![shortcut("view", V)]);
        board.calls();
        assert_eq!(board.check(&shortcut("start", V)), None);
        assert_eq!(board.calls(), "");
        assert_eq!(board.check(&shortcut("start", S_KEY)), None);
        assert_eq!(board.calls(), "+2 -2");
        assert_eq!(board.press(2), None);
        let taken = board.check(&shortcut("start", P));
        assert_eq!(taken, Some(ShortcutProblem::TakenByApp));
        let f12 = board.check(&shortcut("start", 0x0007_0045));
        assert_eq!(f12, Some(ShortcutProblem::KeyNotUsable));

        board.system.stuck.push(4);
        assert_eq!(board.check(&shortcut("start", S_KEY)), None);
        board.system.stuck.clear();
        board.calls();
        board.settle();
        assert_eq!(board.calls(), "-4");
    }

    #[test]
    fn a_label_is_what_is_printed_on_the_key() {
        assert_eq!(label("a").as_deref(), Some("A"));
        assert_eq!(label("é").as_deref(), Some("É"));
        assert_eq!(label("ы").as_deref(), Some("Ы"));
        assert_eq!(label("ß").as_deref(), Some("ß"));
        assert_eq!(label(" ^").as_deref(), Some("^"));
        for nothing in ["", " ", "\u{10}"] {
            assert_eq!(label(nothing), None);
        }
    }

    #[test]
    fn numbers_stay_below_what_windows_allows() {
        let mut board = board();
        board.apply(vec![shortcut("view", V)]);
        board.last_number = LAST_NUMBER;
        board.apply(vec![shortcut("view", V), shortcut("start", S_KEY)]);
        assert_eq!(board.press(2), Some(("start".into(), Runs::NotifyOnly)));
    }
}
