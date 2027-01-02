//! For `live_*`: checks that change the computer they run on. They only run when asked
//! with `cargo test --test live_tray -- --ignored`, and only on a GitHub runner.

mod event_loop;

use std::pin::Pin;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::Duration;

use myntra_native::api::common::start;
use myntra_native::base::background::spawn;
use myntra_native::base::main_thread::{When, claim, post};

pub type Check = (
    &'static str,
    fn() -> Pin<Box<dyn Future<Output = ()> + Send>>,
);

const LONGEST: Duration = Duration::from_secs(120);

/// What a push does without. `CHECKS=full` has them all, and so has asking by name.
const LONG: &[&str] = &[
    "nothing happens",
    "more news than there is room for",
    "addresses",
    "servers for names",
    "what does not lead out",
    "the store starts over",
    "it is quick, and idle when all is right",
    "five services, and one that refuses",
    "how long it takes",
    "an update shows",
    "many pictures leave nothing",
];

pub fn is_full() -> bool {
    std::env::var("CHECKS").is_ok_and(|checks| checks == "full")
}

/// One after the other in the background, while the main thread does what the real
/// program does with it.
pub fn live(checks: &'static [Check]) {
    let arguments: Vec<_> = std::env::args().skip(1).collect();
    if !arguments.iter().any(|argument| argument == "--ignored") {
        println!("not asked for: these change the computer");
        return;
    }
    assert!(
        std::env::var_os("GITHUB_ACTIONS").is_some(),
        "only on a GitHub runner"
    );
    let filter = arguments
        .iter()
        .find(|argument| !argument.starts_with("--"));
    let wanted: Vec<_> = checks
        .iter()
        .filter(|(name, _)| match filter {
            Some(filter) => name.contains(filter.as_str()),
            None => is_full() || !LONG.contains(name),
        })
        .collect();

    static FAILED: AtomicU32 = AtomicU32::new(0);
    claim().expect("the main thread");
    start("stage".to_owned(), false).expect("the stage edition");
    spawn(async move {
        for (name, check) in wanted {
            let outcome = match tokio::time::timeout(LONGEST, spawn(check())).await {
                Ok(Ok(())) => "ok",
                Ok(Err(_)) => "FAILED",
                Err(_) => "TOO SLOW",
            };
            println!("{name}: {outcome}");
            FAILED.fetch_add(u32::from(outcome != "ok"), Ordering::SeqCst);
        }
        post(When::Promptly, event_loop::stop).expect("the event loop");
    });
    event_loop::run();
    assert_eq!(FAILED.load(Ordering::SeqCst), 0, "checks failed");
}
