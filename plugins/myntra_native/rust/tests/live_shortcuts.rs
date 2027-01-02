//! The real hotkeys without an interface: how long it takes to have them, and that the
//! system has all of them back. What a hand on the keyboard finds is in
//! `probe/src/shortcuts.rs`.

mod support;

use std::time::{Duration, Instant};

use myntra_native::api::common::Runs;
use myntra_native::api::shortcuts::{Shortcut, ShortcutModifier, ShortcutProblem};
use myntra_native::shortcuts::{apply, check};

fn main() {
    support::live(&[
        ("they are there in time", || Box::pin(in_time())),
        ("nothing is asked for twice", || Box::pin(no_change())),
        ("all of them come back", || Box::pin(many_times())),
        ("a few are missing", || Box::pin(a_few_missing())),
    ]);
}

const V: u32 = 0x0007_0019;
const S: u32 = 0x0007_0016;
const P: u32 = 0x0007_0013;

fn hotkey(id: &str, usb_key: u32) -> Shortcut {
    Shortcut {
        id: id.to_owned(),
        usb_key,
        modifiers: vec![ShortcutModifier::Control, ShortcutModifier::Alt],
        description: id.to_owned(),
        runs: Runs::NotifyOnly,
    }
}

async fn problems(wanted: Vec<Shortcut>) -> Vec<Option<ShortcutProblem>> {
    let results = apply(wanted).await.expect("the results");
    results.into_iter().map(|result| result.problem).collect()
}

async fn in_time() {
    let first = Instant::now();
    assert!(problems(Vec::new()).await.is_empty());
    println!("  none of them: {:?}", first.elapsed());
    for (what, wanted) in [
        ("the first two", vec![hotkey("view", V), hotkey("start", S)]),
        ("another one", vec![hotkey("view", V), hotkey("start", P)]),
        ("both change", vec![hotkey("view", P), hotkey("start", V)]),
    ] {
        let start = Instant::now();
        assert_eq!(problems(wanted).await, [None, None]);
        println!("  {what}: {:?}", start.elapsed());
        assert!(start.elapsed() < Duration::from_millis(100));
    }
    assert!(problems(Vec::new()).await.is_empty());
}

async fn no_change() {
    let wanted = [hotkey("view", V), hotkey("start", S)];
    problems(wanted.to_vec()).await;
    let start = Instant::now();
    for _ in 0..100 {
        assert_eq!(problems(wanted.to_vec()).await, [None, None]);
    }
    println!("  the same again: {:?}", start.elapsed() / 100);
    problems(Vec::new()).await;
}

/// So often that a number or a handle that is not given back would be missed.
async fn many_times() {
    for _ in 0..2000 {
        assert_eq!(problems(vec![hotkey("view", V)]).await, [None]);
        assert_eq!(problems(vec![hotkey("view", S)]).await, [None]);
    }
    problems(Vec::new()).await;
    for key in [V, S] {
        assert_eq!(check(hotkey("view", key)).await, Ok(None));
    }
}

async fn a_few_missing() {
    let mut bare = hotkey("bare", V);
    bare.modifiers.clear();
    let nowhere = hotkey("nowhere", 0x0007_ffff);
    let modifier = hotkey("modifier", 0x0007_00e0);
    let fine = hotkey("fine", V);
    assert_eq!(
        check(nowhere.clone()).await,
        Ok(Some(ShortcutProblem::KeyNotUsable))
    );
    assert_eq!(
        problems(vec![bare, nowhere, modifier, fine]).await,
        [
            Some(ShortcutProblem::NeedsModifier),
            Some(ShortcutProblem::KeyNotUsable),
            Some(ShortcutProblem::KeyNotUsable),
            None,
        ]
    );
    problems(Vec::new()).await;
}
