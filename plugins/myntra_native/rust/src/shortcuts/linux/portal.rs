//! `org.freedesktop.portal.GlobalShortcuts`: we say what we would like, and the desktop
//! asks the user and keeps the keys. What was ordered last is what counts.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use tokio::sync::watch;

use super::super::keys;
use super::super::rules::Modifiers;
use super::session::{End, Talk};
use super::{layout, refused};
use crate::api::common::Runs;
use crate::api::shortcuts::{Shortcut, ShortcutProblem, ShortcutResult};
use crate::base::{Failure, background};

/// The user may think about it for as long as they like, and nobody waits for that.
const ANSWER_WITHIN: Duration = Duration::from_millis(1500);
const SHORTEST_DELAY: Duration = Duration::from_secs(1);
const LONGEST_DELAY: Duration = Duration::from_secs(30);
/// What the portal has for it. Without a code nobody has answered yet.
const SAID_NO: i32 = 1;

static DESK: Mutex<Option<Desk>> = Mutex::new(None);

fn desk() -> MutexGuard<'static, Option<Desk>> {
    DESK.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Desk {
    orders: watch::Sender<Order>,
    answers: watch::Receiver<Answer>,
}

#[derive(Clone, Default)]
struct Order {
    number: u64,
    wishes: Arc<Vec<Wish>>,
}

pub struct Wish {
    pub id: String,
    pub description: String,
    pub trigger: Option<String>,
    pub runs: Runs,
}

#[derive(Clone, Debug, Default)]
struct Answer {
    number: u64,
    outcome: Outcome,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub enum Outcome {
    #[default]
    Asking,
    /// By id, what the desktop calls the keys.
    Bound(HashMap<String, String>),
    Refused,
    Unsupported,
    Failed(Option<i32>),
}

pub async fn apply(wanted: Vec<Shortcut>) -> Result<Vec<ShortcutResult>, Failure> {
    if wanted.is_empty() && desk().is_none() {
        return Ok(Vec::new());
    }
    let wishes = wishes(&wanted).await;
    let (number, mut answers) = order(wishes);
    let is_done = |answer: &Answer| answer.number == number && answer.outcome != Outcome::Asking;
    let waited = tokio::time::timeout(ANSWER_WITHIN, answers.wait_for(is_done)).await;
    let outcome = match waited {
        Ok(Ok(answer)) => answer.outcome.clone(),
        Ok(Err(_)) => return Err(Failure::closed("shortcuts.gone")),
        Err(_) => Outcome::Asking,
    };
    Ok(results(&wanted, &outcome))
}

async fn wishes(wanted: &[Shortcut]) -> Vec<Wish> {
    let known: Vec<_> = wanted
        .iter()
        .filter_map(|shortcut| keys::find(shortcut.usb_key))
        .collect();
    let named = layout::names(known.clone())
        .await
        .unwrap_or_else(|failure| {
            log::warn!("nobody knows what the keys are called: {failure}");
            Vec::new()
        });
    let names: HashMap<_, _> = known.iter().map(|key| key.usb).zip(named).collect();
    wanted
        .iter()
        .map(|shortcut| Wish {
            id: shortcut.id.clone(),
            description: shortcut.description.clone(),
            trigger: names
                .get(&shortcut.usb_key)
                .and_then(Option::as_deref)
                .map(|name| trigger(Modifiers::of(&shortcut.modifiers), name)),
            runs: shortcut.runs,
        })
        .collect()
}

/// As the specification for shortcuts writes it: `CTRL+ALT+v`.
fn trigger(modifiers: Modifiers, name: &str) -> String {
    let mut trigger = String::new();
    for (is_held, modifier) in [
        (modifiers.control, "CTRL+"),
        (modifiers.alt, "ALT+"),
        (modifiers.shift, "SHIFT+"),
        (modifiers.meta, "LOGO+"),
    ] {
        if is_held {
            trigger.push_str(modifier);
        }
    }
    trigger + name
}

/// The number whose answer counts. The same hotkeys are not ordered twice: the desktop
/// would ask the user again, and other keys are no reason, as they are the user's.
fn order(wishes: Vec<Wish>) -> (u64, watch::Receiver<Answer>) {
    let mut open = desk();
    let desk = open.get_or_insert_with(|| {
        let (orders, taken) = watch::channel(Order::default());
        let (told, answers) = watch::channel(Answer::default());
        background::spawn(keep(taken, told));
        Desk { orders, answers }
    });
    let last = desk.orders.borrow().clone();
    let answer = desk.answers.borrow().clone();
    let has_failed = answer.number == last.number
        && matches!(answer.outcome, Outcome::Unsupported | Outcome::Failed(_));
    let is_same = last.number > 0
        && last.wishes.len() == wishes.len()
        && last
            .wishes
            .iter()
            .zip(&wishes)
            .all(|(last, wish)| last.id == wish.id && last.runs == wish.runs);
    if has_failed || !is_same {
        desk.orders.send_replace(Order {
            number: last.number + 1,
            wishes: wishes.into(),
        });
    }
    (desk.orders.borrow().number, desk.answers.clone())
}

fn results(wanted: &[Shortcut], outcome: &Outcome) -> Vec<ShortcutResult> {
    let with_code = |problem, os_code: Option<i32>| {
        let mut results = refused(wanted, problem);
        for result in &mut results {
            result.os_code = os_code;
        }
        results
    };
    match outcome {
        Outcome::Asking => refused(wanted, ShortcutProblem::NeedsConsent),
        Outcome::Refused => with_code(ShortcutProblem::NeedsConsent, Some(SAID_NO)),
        Outcome::Unsupported => refused(wanted, ShortcutProblem::DesktopUnsupported),
        Outcome::Failed(code) => with_code(ShortcutProblem::Other, *code),
        Outcome::Bound(bound) => wanted
            .iter()
            .map(|shortcut| {
                let shown_as = bound.get(&shortcut.id).filter(|keys| !keys.is_empty());
                let problem = shown_as.is_none().then_some(ShortcutProblem::NeedsConsent);
                ShortcutResult {
                    id: shortcut.id.clone(),
                    problem,
                    os_code: problem.map(|_| SAID_NO),
                    shown_as: shown_as.cloned(),
                }
            })
            .collect(),
    }
}

async fn keep(mut orders: watch::Receiver<Order>, answers: watch::Sender<Answer>) {
    let mut delay = SHORTEST_DELAY;
    loop {
        let order = orders.borrow_and_update().clone();
        let tell = |outcome| {
            let number = order.number;
            answers.send_replace(Answer { number, outcome });
        };
        if order.wishes.is_empty() {
            tell(Outcome::Bound(HashMap::new()));
            if orders.changed().await.is_err() {
                return;
            }
            continue;
        }
        tell(Outcome::Asking);
        let end = match Talk::open().await {
            Ok(mut talk) => {
                let bound = |keys| {
                    delay = SHORTEST_DELAY;
                    tell(Outcome::Bound(keys));
                };
                let end = tokio::select! {
                    end = talk.hold(&order.wishes, bound) => end,
                    _ = orders.changed() => End::Lost,
                };
                talk.close().await;
                end
            }
            Err(error) => {
                log::warn!("no session bus: {error}");
                End::Final(Outcome::Unsupported)
            }
        };
        match end {
            End::Final(outcome) => {
                log::info!("the desktop says: {outcome:?}");
                tell(outcome);
                if orders.changed().await.is_err() {
                    return;
                }
            }
            End::Lost => {
                let is_new = |now: &Order| now.number != order.number;
                match tokio::time::timeout(delay, orders.wait_for(is_new)).await {
                    Ok(Ok(_)) => {}
                    Ok(Err(_)) => return,
                    Err(_) => delay = (delay * 2).min(LONGEST_DELAY),
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::shortcuts::ShortcutModifier;

    fn wanted() -> Vec<Shortcut> {
        ["view", "start"]
            .map(|id| Shortcut {
                id: id.to_owned(),
                usb_key: 0x0007_0019,
                modifiers: vec![ShortcutModifier::Alt],
                description: String::new(),
                runs: Runs::NotifyOnly,
            })
            .into()
    }

    #[test]
    fn every_outcome_has_its_problem() {
        let of = |outcome| {
            let results = results(&wanted(), &outcome);
            assert_eq!(results.len(), 2);
            let last = results.into_iter().next_back().unwrap();
            (last.problem, last.os_code, last.shown_as)
        };
        let consent = Some(ShortcutProblem::NeedsConsent);
        assert_eq!(of(Outcome::Asking), (consent, None, None));
        assert_eq!(of(Outcome::Refused), (consent, Some(1), None));
        let unsupported = Some(ShortcutProblem::DesktopUnsupported);
        assert_eq!(of(Outcome::Unsupported), (unsupported, None, None));
        let other = Some(ShortcutProblem::Other);
        assert_eq!(of(Outcome::Failed(Some(2))), (other, Some(2), None));
        let bound = |keys: &str| {
            Outcome::Bound(HashMap::from([
                ("view".into(), "Alt+V".into()),
                ("start".into(), keys.into()),
            ]))
        };
        assert_eq!(of(bound("Alt+S")), (None, None, Some("Alt+S".into())));
        assert_eq!(of(bound("")), (consent, Some(1), None));
        assert_eq!(of(Outcome::Bound(HashMap::new())), (consent, Some(1), None));
    }

    #[test]
    fn keys_are_written_as_the_specification_has_them() {
        let all = Modifiers {
            control: true,
            alt: true,
            shift: true,
            meta: true,
        };
        assert_eq!(trigger(all, "v"), "CTRL+ALT+SHIFT+LOGO+v");
        let some = Modifiers {
            alt: true,
            ..Default::default()
        };
        assert_eq!(trigger(some, "F5"), "ALT+F5");
    }
}
