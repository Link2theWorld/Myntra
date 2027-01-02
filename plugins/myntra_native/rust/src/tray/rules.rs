//! What a tray is supposed to do, without one.

use std::collections::{HashMap, HashSet};
use std::time::Duration;

use tokio::time::Instant;

use crate::api::common::{Failure, Runs};
use crate::api::tray::{TrayRow, TrayRowKind, TraySpeed};
use crate::base::FailureKind;

/// What the system may still have been busy with when a picture changed it.
const REST: Duration = Duration::from_millis(50);
const SPEED_REST: Duration = Duration::from_secs(1);
const SHORTEST_DELAY: Duration = Duration::from_secs(1);
const LONGEST_DELAY: Duration = Duration::from_secs(30);

/// A row of the menu with the number the system knows it by.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Row {
    pub number: i32,
    pub id: String,
    pub kind: TrayRowKind,
    pub label: String,
    pub shortcut: Option<String>,
    pub enabled: bool,
    pub ticked: bool,
    pub runs: Runs,
    pub children: Vec<Row>,
}

/// A number belongs to one name for as long as the program runs. So a menu that is
/// still open when the rows behind it change says what was meant, whatever has moved.
#[derive(Debug, Default)]
pub struct Numbers(HashMap<String, i32>);

impl Numbers {
    pub fn give(&mut self, rows: Vec<TrayRow>) -> Vec<Row> {
        self.give_below(0, rows)
    }

    fn give_below(&mut self, parent: i32, rows: Vec<TrayRow>) -> Vec<Row> {
        rows.into_iter()
            .enumerate()
            .map(|(nth, row)| {
                let number = match row.kind {
                    TrayRowKind::Line => self.of(format!("\0{parent}/{nth}")),
                    _ => self.of(row.id.clone()),
                };
                Row {
                    number,
                    children: self.give_below(number, row.children),
                    id: row.id,
                    kind: row.kind,
                    label: row.label,
                    shortcut: row.shortcut.filter(|shortcut| !shortcut.is_empty()),
                    enabled: row.enabled,
                    ticked: row.ticked,
                    runs: row.runs,
                }
            })
            .collect()
    }

    fn of(&mut self, name: String) -> i32 {
        let next = i32::try_from(self.0.len() + 1).unwrap_or(i32::MAX);
        *self.0.entry(name).or_insert(next)
    }
}

/// The row with that number, if it can be chosen now.
pub fn choosable(rows: &[Row], number: i32) -> Option<&Row> {
    rows.iter()
        .filter(|row| row.enabled)
        .find_map(|row| match row.kind {
            TrayRowKind::Line => None,
            TrayRowKind::Group => choosable(&row.children, number),
            TrayRowKind::Plain | TrayRowKind::Tick => (row.number == number).then_some(row),
        })
}

/// A choice comes back by its name, so two rows cannot share one.
pub fn check(rows: &[TrayRow]) -> Result<(), Failure> {
    fn walk<'a>(rows: &'a [TrayRow], seen: &mut HashSet<&'a str>) -> Result<(), Failure> {
        for row in rows.iter().filter(|row| row.kind != TrayRowKind::Line) {
            if row.id.is_empty() || !seen.insert(&row.id) {
                let failure = Failure::new(FailureKind::Invalid, "tray.row-name");
                return Err(failure.with_detail(&row.id));
            }
            walk(&row.children, seen)?;
        }
        Ok(())
    }
    walk(rows, &mut HashSet::new())
}

/// All that can be seen of the tray at once.
#[derive(Clone, Debug)]
pub struct Look<I> {
    pub file: String,
    pub template: bool,
    pub icon: I,
    pub label: String,
    pub speed: Option<TraySpeed>,
    pub rows: std::sync::Arc<Vec<Row>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Change {
    /// Nothing is there yet, or what was there is gone.
    pub everything: bool,
    pub icon: bool,
    pub label: bool,
    pub speed: bool,
    pub rows: bool,
}

impl Change {
    const EVERYTHING: Self = Self {
        everything: true,
        icon: true,
        label: true,
        speed: true,
        rows: true,
    };

    fn is_any(self) -> bool {
        self.everything || self.icon || self.label || self.speed || self.rows
    }

    fn is_speed_alone(self) -> bool {
        self.speed && !(self.everything || self.icon || self.label || self.rows)
    }
}

impl<I> Look<I> {
    fn change_from(&self, shown: Option<&Self>) -> Change {
        let Some(shown) = shown else {
            return Change::EVERYTHING;
        };
        Change {
            everything: false,
            icon: (&self.file, self.template) != (&shown.file, shown.template),
            label: self.label != shown.label,
            speed: self.speed != shown.speed,
            rows: self.rows != shown.rows,
        }
    }
}

/// 1, 2, 4 seconds and on, up to half a minute.
#[derive(Debug)]
pub struct Backoff(Duration);

impl Default for Backoff {
    fn default() -> Self {
        Self(SHORTEST_DELAY)
    }
}

impl Backoff {
    pub fn next(&mut self) -> Duration {
        let delay = self.0;
        self.0 = (delay * 2).min(LONGEST_DELAY);
        delay
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }
}

/// What holds the next attempt back after one that failed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
enum Trouble {
    #[default]
    None,
    Until(Instant),
    /// Only the system knows when it is worth it, and says so.
    UntilTold,
}

/// When to do what. After a change there is a short rest, so that of many changes in
/// a row only the first and the last are made.
#[derive(Debug, Default)]
pub struct Pace {
    backoff: Backoff,
    trouble: Trouble,
    rested: Option<Instant>,
    speed_rested: Option<Instant>,
}

#[derive(Debug)]
pub enum Step<I> {
    Show(Look<I>, Change),
    /// Everything is as it should be, or will be once the speed has its turn.
    Rest(Option<Instant>),
    /// There is something to do, and not yet.
    Hold(Instant),
    /// As `Hold`, after a failure; without a time only the system can end it.
    Trouble(Option<Instant>),
}

impl Pace {
    /// A new picture, or word from the system: no reason to wait any longer.
    pub fn try_now(&mut self) {
        self.backoff.reset();
        self.trouble = Trouble::None;
    }

    pub fn succeeded(&mut self, change: Change, now: Instant) {
        self.try_now();
        self.rested = Some(now + REST);
        if change.speed {
            self.speed_rested = Some(now + SPEED_REST);
        }
    }

    pub fn failed(&mut self, will_be_told: bool, now: Instant) {
        self.trouble = if will_be_told {
            Trouble::UntilTold
        } else {
            Trouble::Until(now + self.backoff.next())
        };
    }

    pub fn step<I: Clone>(&self, goal: &Look<I>, shown: Option<&Look<I>>, now: Instant) -> Step<I> {
        let later = |at: Option<Instant>| at.filter(|&at| at > now);
        let mut next = goal.clone();
        let mut wake = None;
        if let Some(shown) = shown
            && let Some(at) = later(self.speed_rested)
            && next.speed.is_some()
            && shown.speed.is_some()
            && next.speed != shown.speed
        {
            next.speed.clone_from(&shown.speed);
            wake = Some(at);
        }
        let change = next.change_from(shown);
        if !change.is_any() {
            return Step::Rest(wake);
        }
        match self.trouble {
            Trouble::UntilTold => return Step::Trouble(None),
            Trouble::Until(at) if at > now => return Step::Trouble(Some(at)),
            _ => {}
        }
        match later(self.rested) {
            Some(at) if !change.everything && !change.is_speed_alone() => Step::Hold(at),
            _ => Step::Show(next, change),
        }
    }
}

/// Windows tells of a double click, and of Enter, as of two clicks.
#[cfg_attr(not(windows), allow(dead_code))]
#[derive(Debug, Default)]
pub struct Clicks(Option<Instant>);

#[cfg_attr(not(windows), allow(dead_code))]
impl Clicks {
    pub fn is_new(&mut self, now: Instant, double: Duration) -> bool {
        let is_new = self.0.is_none_or(|last| now - last > double);
        if is_new {
            self.0 = Some(now);
        }
        is_new
    }
}

/// So that the mark is shown rather than underlining the letter after it.
#[cfg_attr(target_os = "macos", allow(dead_code))]
pub fn doubled(text: &str, mark: char) -> String {
    text.replace(mark, &format!("{mark}{mark}"))
}

/// The beginning of the text, in at most `units` of UTF-16, without half a sign.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn cut(text: &str, units: usize) -> &str {
    let mut length = 0;
    let Some((mut end, _)) = text.char_indices().find(|(_, letter)| {
        length += letter.len_utf16();
        length > units
    }) else {
        return text;
    };
    while end > 0 && is_inside_a_sign(&text[..end], &text[end..]) {
        end = text[..end]
            .char_indices()
            .next_back()
            .map_or(0, |(at, _)| at);
    }
    &text[..end]
}

fn is_inside_a_sign(before: &str, after: &str) -> bool {
    const JOINER: char = '\u{200d}';
    let is_flag = |letter: char| ('\u{1f1e6}'..='\u{1f1ff}').contains(&letter);
    let belongs_to_the_last = |letter: char| {
        matches!(letter,
            JOINER | '\u{20e3}' | '\u{0300}'..='\u{036f}' | '\u{fe00}'..='\u{fe0f}'
            | '\u{1f3fb}'..='\u{1f3ff}' | '\u{e0020}'..='\u{e007f}')
    };
    let flags = before.chars().rev().take_while(|&letter| is_flag(letter));
    before.ends_with(JOINER)
        || after.starts_with(belongs_to_the_last)
        || (after.starts_with(is_flag) && flags.count() % 2 == 1)
}

#[cfg_attr(windows, allow(dead_code))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Modifier {
    Control,
    Alt,
    Shift,
    Meta,
}

/// Takes apart what the interface writes, `⌃⌥S` on a Mac and `Ctrl+Alt+S` elsewhere.
#[cfg_attr(windows, allow(dead_code))]
pub fn keys_of(shortcut: &str) -> (Vec<Modifier>, &str) {
    const WRITTEN: [(&str, Modifier); 9] = [
        ("⌃", Modifier::Control),
        ("⌥", Modifier::Alt),
        ("⇧", Modifier::Shift),
        ("⌘", Modifier::Meta),
        ("Ctrl+", Modifier::Control),
        ("Alt+", Modifier::Alt),
        ("Shift+", Modifier::Shift),
        ("Super+", Modifier::Meta),
        ("Win+", Modifier::Meta),
    ];
    let mut modifiers = Vec::new();
    let mut key = shortcut;
    while let Some((rest, modifier)) = WRITTEN.iter().find_map(|(written, modifier)| {
        let rest = key.strip_prefix(written)?;
        (!rest.is_empty()).then_some((rest, *modifier))
    }) {
        modifiers.push(modifier);
        key = rest;
    }
    (modifiers, key)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    fn row(id: &str) -> TrayRow {
        TrayRow {
            id: id.to_owned(),
            kind: TrayRowKind::Plain,
            label: id.to_uppercase(),
            shortcut: None,
            enabled: true,
            ticked: false,
            runs: Runs::NotifyOnly,
            children: Vec::new(),
        }
    }

    fn line() -> TrayRow {
        TrayRow {
            kind: TrayRowKind::Line,
            ..row("")
        }
    }

    fn group(id: &str, children: Vec<TrayRow>) -> TrayRow {
        TrayRow {
            kind: TrayRowKind::Group,
            children,
            ..row(id)
        }
    }

    fn look(label: &str, speed: Option<&str>) -> Look<()> {
        Look {
            file: "a.png".to_owned(),
            template: false,
            icon: (),
            label: label.to_owned(),
            speed: speed.map(|up| TraySpeed {
                up: up.to_owned(),
                down: String::new(),
            }),
            rows: Arc::default(),
        }
    }

    #[test]
    fn a_number_stays_with_its_name_wherever_the_row_goes() {
        let mut numbers = Numbers::default();
        let before = numbers.give(vec![row("show"), row("pause"), row("exit")]);
        let after = numbers.give(vec![
            row("show"),
            row("reconnect"),
            group("more", vec![row("pause"), line(), line()]),
            row("exit"),
        ]);
        let number = |rows: &[Row], id: &str| rows.iter().find(|row| row.id == id).unwrap().number;
        assert_eq!(number(&before, "show"), number(&after, "show"));
        assert_eq!(number(&before, "exit"), number(&after, "exit"));
        assert_eq!(number(&before, "pause"), after[2].children[0].number);

        let mut all: Vec<_> = after.iter().map(|row| row.number).collect();
        all.extend(after[2].children.iter().map(|row| row.number));
        let different: HashSet<_> = all.iter().collect();
        assert_eq!(different.len(), all.len());
        assert!(!all.contains(&0));
    }

    #[test]
    fn only_what_is_there_and_enabled_can_be_chosen() {
        let mut off = row("off");
        off.enabled = false;
        let mut closed = group("closed", vec![row("inside")]);
        closed.enabled = false;
        let rows = Numbers::default().give(vec![
            row("on"),
            off,
            line(),
            closed,
            group("open", vec![group("deeper", vec![row("leaf")])]),
        ]);
        fn all(rows: &[Row]) -> Vec<&Row> {
            rows.iter()
                .flat_map(|row| std::iter::once(row).chain(all(&row.children)))
                .collect()
        }
        let chosen: Vec<_> = all(&rows)
            .into_iter()
            .filter_map(|row| choosable(&rows, row.number))
            .map(|row| row.id.as_str())
            .collect();
        assert_eq!(chosen, ["on", "leaf"]);
        assert_eq!(choosable(&rows, 0), None);
        assert_eq!(choosable(&rows, 99), None);
    }

    #[test]
    fn two_rows_with_one_name_are_refused() {
        assert!(check(&[row("a"), line(), line(), group("b", vec![row("c")])]).is_ok());
        for rows in [
            vec![row("a"), row("a")],
            vec![row("a"), group("b", vec![row("a")])],
            vec![row("")],
        ] {
            assert_eq!(check(&rows).unwrap_err().code, "tray.row-name");
        }
    }

    #[test]
    fn a_failure_is_tried_again_ever_more_slowly() {
        let mut backoff = Backoff::default();
        let delays: Vec<_> = (0..7).map(|_| backoff.next().as_secs()).collect();
        assert_eq!(delays, [1, 2, 4, 8, 16, 30, 30]);
        backoff.reset();
        assert_eq!(backoff.next().as_secs(), 1);
    }

    #[test]
    fn a_change_says_what_has_to_be_done() {
        let (one, two) = (look("a", None), look("b", Some("1")));
        assert_eq!(one.change_from(None), Change::EVERYTHING);
        assert!(!one.change_from(Some(&one)).is_any());
        let change = two.change_from(Some(&one));
        assert!(change.label && change.speed && !change.icon && !change.rows && !change.everything);
        let template = Look {
            template: true,
            ..one.clone()
        };
        assert!(template.change_from(Some(&one)).icon);
    }

    #[test]
    fn a_speed_changes_once_a_second_and_goes_at_once() {
        let start = Instant::now();
        let after = |milliseconds| start + Duration::from_millis(milliseconds);
        let mut pace = Pace::default();
        let shown = look("a", Some("1"));
        pace.succeeded(Change::EVERYTHING, start);

        let faster = look("a", Some("2"));
        assert!(matches!(
            pace.step(&faster, Some(&shown), after(900)),
            Step::Rest(Some(at)) if at == after(1000)
        ));
        assert!(matches!(
            pace.step(&faster, Some(&shown), after(1000)),
            Step::Show(look, _) if look.speed == faster.speed
        ));
        // What else has changed does not wait for the speed.
        assert!(matches!(
            pace.step(&look("b", Some("2")), Some(&shown), after(900)),
            Step::Show(look, change) if look.speed == shown.speed && !change.speed
        ));
        assert!(matches!(
            pace.step(&look("a", None), Some(&shown), after(10)),
            Step::Show(look, _) if look.speed.is_none()
        ));
    }

    #[test]
    fn many_changes_at_once_leave_a_rest_between_two() {
        let start = Instant::now();
        let mut pace = Pace::default();
        pace.succeeded(Change::EVERYTHING, start);
        let (shown, next) = (look("a", None), look("b", None));
        assert!(matches!(
            pace.step(&next, Some(&shown), start),
            Step::Hold(at) if at == start + REST
        ));
        assert!(matches!(
            pace.step(&next, Some(&shown), start + REST),
            Step::Show(..)
        ));
        assert!(matches!(
            pace.step(&shown, Some(&shown), start),
            Step::Rest(None)
        ));
        assert!(matches!(pace.step(&next, None, start), Step::Show(..)));
    }

    #[test]
    fn two_clicks_in_a_double_click_are_one() {
        let start = Instant::now();
        let double = Duration::from_millis(500);
        let mut clicks = Clicks::default();
        assert!(clicks.is_new(start, double));
        assert!(!clicks.is_new(start + double / 2, double));
        assert!(!clicks.is_new(start + double, double));
        assert!(clicks.is_new(start + double * 3, double));
    }

    #[test]
    fn a_mark_is_doubled() {
        assert_eq!(doubled("Q&A & R", '&'), "Q&&A && R");
        assert_eq!(doubled("a_b", '_'), "a__b");
    }

    #[test]
    fn a_long_text_ends_before_a_sign_rather_than_in_it() {
        assert_eq!(cut("short", 127), "short");
        assert_eq!(cut("abcdef", 3), "abc");
        assert_eq!(cut("文字很长", 2), "文字");
        assert_eq!(cut("ab😀", 3), "ab");
        assert_eq!(cut("ab😀", 4), "ab😀");
        let family = "a👨\u{200d}👩\u{200d}👧";
        for units in 1..family.encode_utf16().count() {
            assert_eq!(cut(family, units), "a");
        }
        assert_eq!(cut("🇨🇳🇯🇵", 6), "🇨🇳");
        assert_eq!(cut("a👍🏽", 4), "a");
        assert_eq!(cut("e\u{301}x", 1), "");
        let long = "网".repeat(200);
        assert_eq!(cut(&long, 127).encode_utf16().count(), 127);
    }

    #[test]
    fn a_shortcut_comes_apart_as_it_was_written() {
        use Modifier::{Alt, Control, Meta, Shift};
        assert_eq!(keys_of("⌃⌥⇧⌘S"), (vec![Control, Alt, Shift, Meta], "S"));
        assert_eq!(keys_of("Ctrl+Alt+S"), (vec![Control, Alt], "S"));
        assert_eq!(keys_of("Shift+Super+F5"), (vec![Shift, Meta], "F5"));
        assert_eq!(keys_of("Ctrl++"), (vec![Control], "+"));
        assert_eq!(keys_of("Alt+Alt+"), (vec![Alt], "Alt+"));
        assert_eq!(keys_of("F12"), (vec![], "F12"));
    }
}
