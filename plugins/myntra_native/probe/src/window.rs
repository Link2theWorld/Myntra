//! The main window, from outside. What a desktop cannot be asked is left out there, and
//! said so.

#[cfg(target_os = "linux")]
#[path = "window/linux.rs"]
mod desk;
#[cfg(target_os = "macos")]
#[path = "window/macos.rs"]
mod desk;
#[cfg(windows)]
#[path = "window/windows.rs"]
mod desk;

use std::thread::sleep;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::hand::{self, Button, Place};
use crate::look::{Seen, windows_of};
use crate::stage::{Stage, eventually};
use crate::{Check, is_full};

pub const CHECKS: &[Check] = &[
    ("it comes up in time", comes_up_in_time),
    ("it opens where it was left", opens_where_it_was),
    ("the size a user gave it comes back", comes_back_as_sized),
    (
        "a record that does not fit ends in reach",
        ends_within_reach,
    ),
    ("it is maximized again", is_maximized_again),
    ("three presses are three turns", three_presses),
    ("one press brings it to the front", one_press),
    ("nothing is drawn that nobody sees", draws_only_when_seen),
    ("a locked screen stops the picture", stops_behind_a_lock),
    ("it is never black or see-through", is_opaque),
    ("the title bar maximizes", title_bar_maximizes),
    ("a hole in the title bar stays put", hole_stays_put),
    ("closing only asks", closing_only_asks),
    ("the page of a failure can be closed", failure_page),
    #[cfg(unix)]
    ("a signal is a request to quit", signal_asks),
    #[cfg(not(target_os = "macos"))]
    ("it stays on top", stays_on_top),
    #[cfg(windows)]
    (
        "a hidden window leaves a game alone",
        desk::leaves_a_game_alone,
    ),
    #[cfg(windows)]
    ("maximized leaves the taskbar", desk::leaves_the_taskbar),
    #[cfg(windows)]
    ("every part of the frame is known", desk::parts_of_the_frame),
    #[cfg(windows)]
    ("the top edge can be dragged", desk::top_edge),
    #[cfg(windows)]
    ("the menu of the window opens", desk::window_menu),
    #[cfg(windows)]
    ("a size changed while hidden is undone", desk::hidden_change),
    #[cfg(windows)]
    ("a shutdown waits for the settings", desk::shutdown),
    #[cfg(windows)]
    ("an installer gets it to leave", desk::installer),
    #[cfg(windows)]
    ("the runner is as it has to be", desk::runner),
    #[cfg(target_os = "macos")]
    ("the Dock keeps no icon", desk::dock),
    #[cfg(target_os = "macos")]
    ("quitting waits for the answer", desk::quitting),
    #[cfg(target_os = "macos")]
    ("the end of the session is told apart", desk::session_ends),
    #[cfg(target_os = "macos")]
    ("hiding leaves full screen first", desk::full_screen),
    #[cfg(target_os = "macos")]
    ("a double click obeys the settings", desk::double_click),
    #[cfg(target_os = "macos")]
    ("the runner is as it has to be", desk::runner),
    #[cfg(target_os = "linux")]
    ("without a tray it minimizes", desk::minimizes_instead),
    #[cfg(target_os = "linux")]
    (
        "the login service can lock the screen",
        desk::locked_by_login,
    ),
    #[cfg(target_os = "linux")]
    ("the menu of the window opens", desk::window_menu),
    #[cfg(target_os = "linux")]
    ("a size changed while hidden is undone", desk::hidden_change),
    #[cfg(target_os = "linux")]
    ("it survives the loss of a display", desk::lost_display),
    #[cfg(target_os = "linux")]
    ("the runner is as it has to be", desk::runner),
    ("a minute of dragging does no harm", minute_of_dragging),
];

/// A place that every screen here has room for.
const SPOT: [f64; 4] = [140.0, 90.0, 480.0, 520.0];

fn open(setup: &Value) -> Stage {
    let mut stage = Stage::open(&["--closed"]);
    stage.ask(&format!("window.open {setup}")).expect("open");
    hides_for_good(&mut stage);
    stage
}

/// Instead of only minimizing it, which is what it does where nothing shows a tray.
fn hides_for_good(stage: &mut Stage) {
    stage
        .ask(r#"window.leaving {"leaving":true}"#)
        .expect("leaving");
}

fn placement([left, top, width, height]: [f64; 4]) -> Value {
    json!({"left": left, "top": top, "width": width, "height": height})
}

/// On the screen and in front.
fn shown(setup: &Value) -> Stage {
    let mut stage = open(setup);
    stage.ask("window.show").expect("show");
    eventually("the window", || !windows_of(stage.pid()).is_empty());
    sleep(Duration::from_millis(500));
    hand::raise(stage.pid());
    stage
}

fn seen(stage: &Stage) -> Seen {
    eventually("the window", || !windows_of(stage.pid()).is_empty());
    windows_of(stage.pid()).swap_remove(0)
}

/// Windows puts a minimized one far off the screen.
pub fn is_seen(stage: &Stage) -> bool {
    windows_of(stage.pid())
        .iter()
        .any(|window| window.left > -30_000.0)
}

fn snapshot(stage: &mut Stage) -> Value {
    stage.ask("window.snapshot").expect("the snapshot")
}

fn bounds(snapshot: &Value) -> [f64; 4] {
    let length = |index: usize| snapshot["bounds"][index].as_f64().expect("a number");
    [length(0), length(1), length(2), length(3)]
}

/// Waits for what the window says of itself, which comes a little after it is so.
fn until(stage: &mut Stage, what: &str, is_so: impl Fn(&Value) -> bool) -> Value {
    let end = Instant::now() + Duration::from_secs(5);
    loop {
        let now = snapshot(stage);
        if is_so(&now) {
            return now;
        }
        assert!(Instant::now() < end, "never {what}: {now}");
        sleep(Duration::from_millis(20));
    }
}

fn is_near(one: &[f64], other: &[f64]) -> bool {
    one.iter()
        .zip(other)
        .all(|(one, other)| (one - other).abs() <= 1.0)
}

fn place_of(seen: &Seen) -> [f64; 4] {
    [seen.left, seen.top, seen.width, seen.height]
}

/// What a desktop that places windows by itself can promise.
fn compared(stage: &mut Stage, place: [f64; 4]) -> Vec<f64> {
    if snapshot(stage)["canPosition"] == true {
        place.to_vec()
    } else {
        place[2..].to_vec()
    }
}

fn comes_up_in_time() {
    let mut stage = None;
    for turn in ["the first time", "again", "and again"] {
        drop(stage.take());
        let start = Instant::now();
        let started = stage.insert(Stage::open(&[]));
        eventually("the window", || is_seen(started));
        println!(
            "  up {} ms after the start, {turn}",
            start.elapsed().as_millis()
        );
    }
    let mut stage = stage.expect("the last one");
    hides_for_good(&mut stage);
    let mut took = Vec::new();
    for _ in 0..8 {
        stage.ask("window.hide").expect("hide");
        eventually("nothing", || !is_seen(&stage));
        sleep(Duration::from_millis(600));
        let start = Instant::now();
        stage.ask("window.show").expect("show");
        let answered = start.elapsed();
        eventually("the window", || is_seen(&stage));
        took.push((start.elapsed().as_millis(), answered.as_millis()));
    }
    took.sort_unstable();
    println!("  from hidden to seen, and to the answer, in ms: {took:?}");
    // A desktop on Wayland takes longer to ask than the window takes to come.
    let limit = desk::SHOWING.as_millis();
    assert!(took[took.len() / 2].0 <= limit, "more than {limit} ms");
}

fn opens_where_it_was() {
    let mut stage = open(&placement(SPOT));
    assert!(!is_seen(&stage), "it shows itself");
    assert_eq!(snapshot(&mut stage)["visible"], false);
    stage.ask("window.show").expect("show");
    let now = until(&mut stage, "visible", |now| now["visible"] == true);
    sleep(Duration::from_secs(1));
    let (wanted, came) = (SPOT, bounds(&snapshot(&mut stage)));
    let outside = place_of(&seen(&stage));
    println!("  {wanted:?} came as {came:?}, and from outside {outside:?}; {now}");
    let (wanted, came) = (compared(&mut stage, wanted), compared(&mut stage, came));
    assert!(is_near(&wanted, &came));
    // X11 without a compositor has a narrow frame around the picture.
    let outside = compared(&mut stage, outside);
    let room: Vec<_> = wanted
        .iter()
        .zip(&outside)
        .map(|(a, b)| (a - b).abs())
        .collect();
    assert!(room.iter().all(|gap| *gap <= 10.0), "{room:?}");
}

/// By the mouse, as tall as the screen allows, then ended hard, and opened hidden and
/// then shown, as at a silent start.
fn comes_back_as_sized() {
    let mut stage = shown(&placement([200.0, 60.0, 460.0, 440.0]));
    stage.ask("window.listen").expect("listen");
    let before = seen(&stage);
    let corner = Place {
        x: before.left + before.width + desk::grip(),
        y: before.top + before.height + desk::grip(),
    };
    let to = Place {
        x: corner.x - 40.0,
        y: corner.y + 90.0,
    };
    hand::drag(corner, to);
    let released = Instant::now();
    let saved = stage.event("window.placement", Duration::from_secs(5));
    println!("  told within {} ms", 500 + released.elapsed().as_millis());
    let after = seen(&stage);
    println!("  {before:?} to {after:?}, saved as {saved}");
    assert!((after.width - before.width + 40.0).abs() <= 6.0);
    assert!((after.height - before.height - 90.0).abs() <= 6.0);
    drop(stage);

    let mut again = open(&saved);
    again.ask("window.hide").expect("hide");
    sleep(Duration::from_millis(500));
    assert!(!is_seen(&again));
    again.ask("window.show").expect("show");
    sleep(Duration::from_secs(1));
    let back = seen(&again);
    println!("  came back as {back:?}");
    let back = compared(&mut again, place_of(&back));
    let after = compared(&mut again, place_of(&after));
    assert!(is_near(&back, &after));
    let same = again.ask("window.placement").expect("the place");
    assert!((same["height"].as_f64().unwrap() - saved["height"].as_f64().unwrap()).abs() <= 1.0);
}

fn ends_within_reach() {
    for wanted in [
        [200.0, 100.0, 9000.0, 9000.0],
        [5000.0, 100.0, 700.0, 500.0],
        [-3000.0, -3000.0, 700.0, 500.0],
        [100.0, 760.0, 700.0, 500.0],
    ] {
        let mut stage = open(&placement(wanted));
        stage.ask("window.show").expect("show");
        sleep(Duration::from_millis(700));
        let displays = stage.ask("window.displays").expect("the displays");
        let [left, top, width, height] = bounds(&snapshot(&mut stage));
        println!("  {wanted:?} came as {:?}", [left, top, width, height]);
        let area = |index: usize| displays[0]["workArea"][index].as_f64().unwrap();
        assert!(width <= area(2) + 1.0 && height <= area(3) + 1.0);
        if snapshot(&mut stage)["canPosition"] == true {
            assert!(top >= area(1) - 1.0 && top + 28.0 <= area(1) + area(3));
            let in_reach = (left + width).min(area(0) + area(2)) - left.max(area(0));
            assert!(in_reach >= width / 2.0);
        }
    }
}

fn is_maximized_again() {
    let mut setup = placement(SPOT);
    setup["maximized"] = true.into();
    let mut stage = open(&setup);
    stage.ask("window.show").expect("show");
    until(&mut stage, "maximized", |now| now["maximized"] == true);
    sleep(Duration::from_millis(700));
    let big = seen(&stage);
    stage.ask("window.hide").expect("hide");
    let saved = stage.ask("window.placement").expect("the place");
    assert_eq!(saved["maximized"], true, "{saved}");
    assert!(
        (saved["width"].as_f64().unwrap() - SPOT[2]).abs() <= 1.0,
        "{saved}"
    );
    stage.ask("window.show").expect("show");
    until(&mut stage, "maximized", |now| now["maximized"] == true);
    stage.ask("window.toggleMaximized").expect("restore");
    until(&mut stage, "plain", |now| now["maximized"] == false);
    sleep(Duration::from_secs(1));
    let came = bounds(&snapshot(&mut stage));
    println!("  {big:?}, then {came:?}");
    assert!(is_near(
        &compared(&mut stage, came),
        &compared(&mut stage, SPOT)
    ));
}

fn three_presses() {
    let mut stage = open(&placement(SPOT));
    let pauses: &[u64] = if is_full() {
        &[0, 30, 120, 700]
    } else {
        &[0, 700]
    };
    for &pause in pauses {
        for _ in 0..3 {
            stage.ask("window.toggle").expect("toggle");
            sleep(Duration::from_millis(pause));
        }
        let end = Duration::from_millis(900);
        sleep(end);
        assert!(
            is_seen(&stage),
            "{pause} ms between: three from hidden, {}",
            snapshot(&mut stage)
        );
        let had_keyboard = snapshot(&mut stage)["focused"] == true;
        for _ in 0..3 {
            stage.ask("window.toggle").expect("toggle");
            sleep(Duration::from_millis(pause));
        }
        sleep(end);
        let now = snapshot(&mut stage);
        // Without the keyboard the first of the three only fetches it.
        assert_eq!(
            is_seen(&stage),
            !had_keyboard,
            "{pause} ms between, had the keyboard: {had_keyboard}, {now}"
        );
        println!("  {pause} ms between, had the keyboard: {had_keyboard}");
        stage.ask("window.hide").expect("hide");
        eventually("nothing", || !is_seen(&stage));
    }
}

fn one_press() {
    let mut stage = shown(&placement(SPOT));
    stage.ask("window.minimize").expect("minimize");
    eventually("nothing", || !is_seen(&stage));
    sleep(Duration::from_millis(500));
    stage.ask("window.toggle").expect("toggle");
    eventually("the window", || is_seen(&stage));
    until(&mut stage, "restored", |now| now["minimized"] == false);

    let Some(cover) = desk::cover(SPOT) else {
        println!("  nothing can be put in front of it here");
        return;
    };
    assert_eq!(desk::is_in_front(stage.pid()), Some(false));
    until(&mut stage, "covered", |now| now["focused"] == false);
    desk::hand_over(stage.pid());
    stage.ask("window.toggle").expect("toggle");
    eventually("the window in front", || {
        desk::is_in_front(stage.pid()) == Some(true)
    });
    until(&mut stage, "focused", |now| now["focused"] == true);
    stage.ask("window.toggle").expect("toggle");
    eventually("nothing", || !is_seen(&stage));
    drop(cover);
}

/// Of one second, from `after` milliseconds after the order on.
fn drawn(stage: &mut Stage, after: u64) -> u64 {
    sleep(Duration::from_millis(after));
    stage.ask("window.frames").expect("the frames so far");
    sleep(Duration::from_secs(1));
    let frames = stage.ask("window.frames").expect("the frames");
    frames["drawn"].as_u64().expect("a number")
}

fn draws_only_when_seen() {
    let mut stage = shown(&placement(SPOT));
    for order in ["window.hide", "window.minimize"] {
        assert!(drawn(&mut stage, 300) > 10, "before {order}");
        stage.ask(order).expect("the order");
        let unseen = drawn(&mut stage, 900);
        let asleep = stage.ask("window.frames").expect("the frames");
        stage.ask("window.show").expect("show");
        let back = drawn(&mut stage, 300);
        println!("  {order}: {unseen} a second, and {back} once it is back; {asleep}");
        assert_eq!(unseen, 0, "{order}");
        assert!(back > 10, "{order}");
    }
}

fn stops_behind_a_lock() {
    let mut stage = shown(&placement(SPOT));
    assert!(drawn(&mut stage, 300) > 10);
    let Some(lock) = desk::lock(stage.pid()) else {
        println!("  this desktop cannot be told that it is locked");
        return;
    };
    until(&mut stage, "dark", |now| now["screenDark"] == true);
    assert_eq!(drawn(&mut stage, 500), 0);
    drop(lock);
    until(&mut stage, "light", |now| now["screenDark"] == false);
    assert!(drawn(&mut stage, 300) > 10);
}

/// The stage paints one colour up to its edges, so anything else there is something
/// behind it, or the black that is left of a picture that did not come.
fn is_opaque() {
    let mut stage = shown(&placement(SPOT));
    let looks_right = |stage: &Stage, when: &str| {
        let window = seen(stage);
        for (right, down) in [(0.5, 0.1), (0.15, 0.5), (0.85, 0.5), (0.5, 0.9)] {
            let at = Place {
                x: window.left + window.width * right,
                y: window.top + window.height * down,
            };
            let Some(color) = desk::color_at(at) else {
                println!("  no picture can be taken here");
                return;
            };
            let is_right = color
                .iter()
                .zip([0xF2u8, 0xF5, 0xF8])
                .all(|(seen, painted)| seen.abs_diff(painted) <= 12);
            assert!(is_right, "{when}: {color:?} at {right} {down}");
        }
    };
    looks_right(&stage, "at first");
    for turn in 0..3 {
        stage.ask("window.hide").expect("hide");
        sleep(Duration::from_millis(700));
        stage.ask("window.show").expect("show");
        sleep(Duration::from_millis(900));
        looks_right(&stage, &format!("shown again, {turn}"));
    }
    for turn in 0..20 {
        let order = json!({"dark": turn % 2 == 0});
        stage.ask(&format!("window.look {order}")).expect("look");
        sleep(Duration::from_millis(60));
    }
    sleep(Duration::from_millis(500));
    looks_right(&stage, "after 20 changes of the look");
}

fn middle_of_the_bar(window: &Seen) -> Place {
    Place {
        x: window.left + window.width / 2.0,
        y: window.top + 20.0,
    }
}

fn title_bar_maximizes() {
    if !desk::DOUBLE_CLICK_MAXIMIZES {
        println!("  a setting decides that here");
        return;
    }
    let mut stage = shown(&placement(SPOT));
    let before = bounds(&snapshot(&mut stage));
    hand::click(middle_of_the_bar(&seen(&stage)), Button::Left, 2);
    until(&mut stage, "maximized", |now| now["maximized"] == true);
    sleep(Duration::from_secs(1));
    let big = seen(&stage);
    assert!(big.width > before[2] + 100.0, "{big:?}");
    hand::click(middle_of_the_bar(&big), Button::Left, 2);
    until(&mut stage, "plain", |now| now["maximized"] == false);
    sleep(Duration::from_secs(1));
    let after = bounds(&snapshot(&mut stage));
    assert!(is_near(&before[2..], &after[2..]), "{before:?} {after:?}");
}

fn hole_stays_put() {
    let mut stage = shown(&placement(SPOT));
    stage.ask("skeleton.presses").expect("the presses");
    let hole = json!({"holes": [[0.0, 0.0, 2000.0, 40.0]]});
    stage
        .ask(&format!("window.titleBar {hole}"))
        .expect("a hole");
    let before = seen(&stage);
    let from = middle_of_the_bar(&before);
    // Nobody presses the moment the pointer is there.
    hand::point(from);
    sleep(Duration::from_millis(200));
    hand::drag(
        from,
        Place {
            x: from.x + 50.0,
            y: from.y + 50.0,
        },
    );
    let press = stage.event("skeleton.pressed", Duration::from_secs(3));
    println!("  {press}");
    assert_eq!(seen(&stage), before);
    // With the hole gone the same press moves it, and the interface hears nothing.
    stage.ask("window.titleBar").expect("no hole");
    hand::drag(
        from,
        Place {
            x: from.x + 50.0,
            y: from.y + 30.0,
        },
    );
    assert_ne!(seen(&stage), before);
}

fn closing_only_asks() {
    let mut stage = shown(&placement(SPOT));
    stage.ask("window.listen").expect("listen");
    desk::close(&seen(&stage), stage.pid());
    stage.event("window.closeAsked", Duration::from_secs(5));
    sleep(Duration::from_millis(500));
    assert!(is_seen(&stage), "it closed by itself");
}

fn failure_page() {
    let mut stage = Stage::open(&["--closed"]);
    stage.ask("window.openFailurePage").expect("the page");
    eventually("the page", || is_seen(&stage));
    sleep(Duration::from_secs(1));
    let page = seen(&stage);
    println!("  {page:?}");
    assert!((page.width - 680.0).abs() <= 30.0);
    hand::raise(stage.pid());
    desk::close(&page, stage.pid());
    assert!(stage.has_left(Duration::from_secs(5)), "it stays open");
}

#[cfg(unix)]
fn signal_asks() {
    let end = |stage: &Stage| {
        let pid = i32::try_from(stage.pid()).expect("a process id");
        // SAFETY: a process of our own.
        unsafe { libc::kill(pid, libc::SIGTERM) };
    };
    let mut stage = open(&placement(SPOT));
    for leave in [false, true] {
        let order = json!({"leave": leave});
        stage
            .ask(&format!("window.listen {order}"))
            .expect("listen");
        end(&stage);
        let asked = stage.event("window.quitAsked", Duration::from_secs(5));
        assert_eq!(asked["reason"], "signal");
        stage.event("window.answered", Duration::from_secs(5));
        sleep(Duration::from_secs(1));
        snapshot(&mut stage);
    }
    // Where there was nobody to ask it is not a request of the user.
    assert!(!stage.heard("window.closeAsked"));
    stage.tell("quit");
    assert!(stage.has_left(Duration::from_secs(5)));

    let mut stage = open(&placement(SPOT));
    stage.ask("window.listen").expect("listen");
    let start = Instant::now();
    end(&stage);
    stage.event("window.quitAsked", Duration::from_secs(5));
    assert!(stage.has_left(Duration::from_secs(20)));
    println!(
        "  without an answer it left after {} ms",
        start.elapsed().as_millis()
    );
}

#[cfg(not(target_os = "macos"))]
fn stays_on_top() {
    let mut stage = shown(&placement(SPOT));
    let can = snapshot(&mut stage)["canPin"] == true;
    for pinned in [true, false] {
        let order = json!({"pinned": pinned});
        let came = stage.ask(&format!("window.pin {order}"));
        assert_eq!(came, Ok(Value::from(pinned && can)));
        if can {
            assert_eq!(desk::is_on_top(stage.pid()), Some(pinned));
        }
    }
}

/// Back and forth by the edge, which a Mac is known to fall over.
fn minute_of_dragging() {
    let mut stage = shown(&placement(SPOT));
    let end = Instant::now() + Duration::from_secs(60);
    let mut turns = 0;
    while Instant::now() < end {
        let now = seen(&stage);
        let edge = Place {
            x: now.left + now.width + desk::grip(),
            y: now.top + now.height / 2.0,
        };
        let by = if turns % 2 == 0 { 120.0 } else { -120.0 };
        hand::drag(
            edge,
            Place {
                x: edge.x + by,
                y: edge.y,
            },
        );
        let after = seen(&stage);
        assert!(
            (after.width - now.width - by).abs() <= 10.0,
            "turn {turns}: {now:?} to {after:?}"
        );
        turns += 1;
    }
    println!("  {turns} turns, {}", snapshot(&mut stage));
    assert!(drawn(&mut stage, 300) > 10);
}
