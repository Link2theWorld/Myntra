//! Brings what is there in line with what was asked for, one change at a time.

use std::pin::Pin;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use tokio::sync::{Notify, oneshot, watch};
use tokio::time::{Instant, sleep_until, timeout};

use super::rules::{Look, Numbers, Pace, Row, Step, check, choosable};
use super::system::{Hitch, System};
use crate::api::common::{Failure, Runs};
use crate::api::tray::{TrayOutcome, TrayPicture, TrayPlace, TraySpeed};

/// Leaving does not wait any longer for a system that has stopped answering.
const PARTING: Duration = Duration::from_secs(1);

type Answer = oneshot::Sender<Result<TrayOutcome, Failure>>;
type Task = Pin<Box<dyn Future<Output = ()> + Send>>;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Happening {
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    Clicked,
    Chosen(String, Runs),
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    Place(TrayPlace),
}

/// Where the interface leaves what it wants, the system reads what to show, and
/// either says what happened. Nobody waits here.
pub struct Desk {
    state: Mutex<State>,
    poke: Notify,
    gone: watch::Sender<Option<bool>>,
    tell: Box<dyn Fn(Happening) + Send + Sync>,
}

#[derive(Default)]
struct State {
    news: News,
    rows: Arc<Vec<Row>>,
    is_started: bool,
    is_over: bool,
}

#[derive(Default)]
struct News {
    picture: Option<TrayPicture>,
    answers: Vec<Answer>,
    speed: Option<Option<TraySpeed>>,
    is_lost: bool,
    is_over: bool,
}

impl Desk {
    fn new(tell: Box<dyn Fn(Happening) + Send + Sync>) -> Self {
        Self {
            state: Mutex::default(),
            poke: Notify::new(),
            gone: watch::Sender::new(None),
            tell,
        }
    }

    /// What the menu holds from now on. One that is open stays as it is.
    #[cfg_attr(target_os = "linux", allow(dead_code))]
    pub fn rows(&self) -> Arc<Vec<Row>> {
        self.lock().rows.clone()
    }

    /// Nothing happens when that row is gone by now, or cannot be chosen any more.
    pub fn choose(&self, number: i32) {
        let chosen = {
            let state = self.lock();
            let row = choosable(&state.rows, number).filter(|_| !state.is_over);
            row.map(|row| Happening::Chosen(row.id.clone(), row.runs))
        };
        if let Some(chosen) = chosen {
            (self.tell)(chosen);
        }
    }

    #[cfg_attr(target_os = "macos", allow(dead_code))]
    pub fn click(&self) {
        if !self.lock().is_over {
            (self.tell)(Happening::Clicked);
        }
    }

    /// Whatever was there may be gone, and now is a good time to put it back.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    pub fn lost(&self) {
        self.lock().news.is_lost = true;
        self.poke.notify_one();
    }

    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    pub fn place(&self, place: TrayPlace) {
        (self.tell)(Happening::Place(place));
    }

    fn ask(
        &self,
        picture: TrayPicture,
    ) -> Result<oneshot::Receiver<Result<TrayOutcome, Failure>>, Failure> {
        let (answer, answered) = oneshot::channel();
        let mut state = self.lock();
        if state.is_over {
            return Err(dismissed());
        }
        state.news.speed = None;
        state.news.picture = Some(picture);
        state.news.answers.push(answer);
        drop(state);
        self.poke.notify_one();
        Ok(answered)
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

fn dismissed() -> Failure {
    Failure::closed("tray.dismissed")
}

pub struct Engine<S> {
    desk: Arc<Desk>,
    system: fn(Arc<Desk>) -> S,
    spawn: fn(Task),
}

impl<S: System> Engine<S> {
    /// `tell` may be called from any thread and under no lock. Nothing of the system
    /// is made before it is needed.
    pub fn new(
        system: fn(Arc<Desk>) -> S,
        spawn: fn(Task),
        tell: impl Fn(Happening) + Send + Sync + 'static,
    ) -> Self {
        Self {
            desk: Arc::new(Desk::new(Box::new(tell))),
            system,
            spawn,
        }
    }

    pub fn start(&self) {
        let mut state = self.desk.lock();
        if !state.is_started && !state.is_over {
            state.is_started = true;
            drop(state);
            let desk = self.desk.clone();
            let system = (self.system)(desk.clone());
            (self.spawn)(Box::pin(run(desk, system)));
        }
    }

    pub async fn present(&self, mut picture: TrayPicture) -> Result<TrayOutcome, Failure> {
        check(&picture.rows)?;
        if !S::SHOWS_SPEED {
            picture.speed = None;
        }
        let answered = self.desk.ask(picture)?;
        self.start();
        answered
            .await
            .unwrap_or_else(|_| Err(Failure::closed("tray.gone")))
    }

    pub fn set_speed(&self, speed: Option<TraySpeed>) {
        if S::SHOWS_SPEED {
            let mut state = self.desk.lock();
            if state.is_started {
                state.news.speed = Some(speed);
                drop(state);
                self.desk.poke.notify_one();
            }
        }
    }

    /// Can be called again, and before anything was there.
    pub async fn dismiss(&self) -> bool {
        {
            let mut state = self.desk.lock();
            state.is_over = true;
            state.news.is_over = true;
            if !state.is_started {
                return true;
            }
        }
        self.desk.poke.notify_one();
        let mut gone = self.desk.gone.subscribe();
        let is_gone = timeout(PARTING, gone.wait_for(Option::is_some)).await;
        matches!(is_gone, Ok(Ok(gone)) if *gone == Some(true))
    }
}

async fn run<S: System>(desk: Arc<Desk>, mut system: S) {
    let mut numbers = Numbers::default();
    let mut pace = Pace::default();
    let mut goal: Option<Look<S::Icon>> = None;
    let mut shown: Option<Look<S::Icon>> = None;
    let mut waiting: Vec<Answer> = Vec::new();
    loop {
        let news = std::mem::take(&mut desk.lock().news);
        waiting.extend(news.answers);
        if news.is_over {
            settle(&mut waiting, &Err(dismissed()));
            let is_gone = system.remove().await;
            desk.gone.send_replace(Some(is_gone));
            return;
        }
        if let Some(picture) = news.picture {
            match prepare::<S>(picture, goal.as_ref(), &mut numbers).await {
                Ok(look) => {
                    desk.lock().rows = look.rows.clone();
                    goal = Some(look);
                    pace.try_now();
                }
                Err(failure) => {
                    log::error!("the tray stays as it was: {failure}");
                    settle(&mut waiting, &Err(failure));
                }
            }
        }
        if let (Some(goal), Some(speed)) = (&mut goal, news.speed) {
            goal.speed = speed;
        }
        if news.is_lost {
            shown = None;
            pace.try_now();
            if let Some(goal) = &mut goal
                && let Ok(icon) = S::load(&goal.file).await
            {
                goal.icon = icon;
            }
        }
        let step = match &goal {
            Some(goal) => pace.step(goal, shown.as_ref(), Instant::now()),
            None => Step::Rest(None),
        };
        let wake = match step {
            Step::Show(look, change) => {
                match system.show(&look, change).await {
                    Ok(()) => {
                        shown = Some(look);
                        pace.succeeded(change, Instant::now());
                        settle(&mut waiting, &Ok(TrayOutcome::Shown));
                    }
                    Err(hitch) => {
                        let (failure, will_be_told) = match hitch {
                            Hitch::Later(failure) => (failure, false),
                            Hitch::Told(failure) => (failure, true),
                        };
                        log::error!("the tray is not there yet: {failure}");
                        // Nobody knows how far it got.
                        shown = None;
                        pace.failed(will_be_told, Instant::now());
                        settle(&mut waiting, &Ok(TrayOutcome::Retrying));
                    }
                }
                continue;
            }
            Step::Rest(wake) => {
                settle(&mut waiting, &Ok(TrayOutcome::Shown));
                wake
            }
            Step::Trouble(wake) => {
                settle(&mut waiting, &Ok(TrayOutcome::Retrying));
                wake
            }
            Step::Hold(at) => Some(at),
        };
        tokio::select! {
            () = desk.poke.notified() => {}
            () = async { sleep_until(wake.unwrap_or_else(Instant::now)).await }, if wake.is_some() => {}
        }
    }
}

async fn prepare<S: System>(
    picture: TrayPicture,
    goal: Option<&Look<S::Icon>>,
    numbers: &mut Numbers,
) -> Result<Look<S::Icon>, Failure> {
    let icon = match goal.filter(|goal| goal.file == picture.icon_file) {
        Some(goal) => goal.icon.clone(),
        None => S::load(&picture.icon_file).await?,
    };
    Ok(Look {
        file: picture.icon_file,
        template: picture.template,
        icon,
        label: picture.label,
        speed: picture.speed,
        rows: Arc::new(numbers.give(picture.rows)),
    })
}

fn settle(waiting: &mut Vec<Answer>, answer: &Result<TrayOutcome, Failure>) {
    for waiting in waiting.drain(..) {
        let _ = waiting.send(answer.clone());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::tray::{TrayRow, TrayRowKind};
    use crate::base::FailureKind;
    use crate::tray::rules::Change;
    use std::collections::VecDeque;
    use std::sync::LazyLock;

    /// What one pretended system was asked to do, and what it is to answer. A test
    /// gets one of its own by the name of its icons.
    #[derive(Default)]
    struct Played {
        calls: Vec<String>,
        answers: VecDeque<Option<Hitch>>,
        slow: Duration,
        /// Stands still, as Explorer can.
        hangs: bool,
        removed: bool,
    }

    static PLAYED: LazyLock<Mutex<std::collections::HashMap<String, Played>>> =
        LazyLock::new(Mutex::default);

    struct Pretended(String);

    fn with<T>(name: &str, act: impl FnOnce(&mut Played) -> T) -> T {
        act(PLAYED.lock().unwrap().entry(name.to_owned()).or_default())
    }

    fn name_of(file: &str) -> String {
        file.split('/').next().unwrap().to_owned()
    }

    impl System for Pretended {
        type Icon = String;
        const SHOWS_SPEED: bool = true;

        async fn load(file: &str) -> Result<String, Failure> {
            if file.ends_with("missing") {
                return Err(Failure::new(FailureKind::Other, "tray.icon").with_detail(file));
            }
            Ok(file.to_owned())
        }

        async fn show(&mut self, look: &Look<String>, change: Change) -> Result<(), Hitch> {
            self.0 = name_of(&look.file);
            let (slow, hangs) = with(&self.0, |played| {
                let speed = look.speed.as_ref().map(|speed| speed.up.as_str());
                let all = if change.everything { "all " } else { "" };
                let speed = speed.map(|speed| format!(" {speed}")).unwrap_or_default();
                played.calls.push(format!("{all}{}{speed}", look.label));
                (played.slow, played.hangs)
            });
            if hangs {
                std::future::pending::<()>().await;
            }
            tokio::time::sleep(slow).await;
            match with(&self.0, |played| played.answers.pop_front().flatten()) {
                Some(hitch) => Err(hitch),
                None => Ok(()),
            }
        }

        async fn remove(&mut self) -> bool {
            with(&self.0, |played| played.removed = true);
            true
        }
    }

    struct Rig {
        name: &'static str,
        engine: Arc<Engine<Pretended>>,
        heard: Arc<Mutex<Vec<Happening>>>,
    }

    impl Rig {
        fn new(name: &'static str) -> Self {
            let heard = Arc::new(Mutex::new(Vec::new()));
            let into = heard.clone();
            Self {
                name,
                engine: Arc::new(Engine::new(
                    |_| Pretended(String::new()),
                    |task| {
                        tokio::spawn(task);
                    },
                    move |happening| into.lock().unwrap().push(happening),
                )),
                heard,
            }
        }

        fn picture(&self, label: &str, rows: &[&str]) -> TrayPicture {
            TrayPicture {
                icon_file: format!("{}/icon", self.name),
                template: false,
                label: label.to_owned(),
                speed: None,
                rows: rows.iter().map(|id| row(id)).collect(),
            }
        }

        async fn present(&self, label: &str) -> Result<TrayOutcome, Failure> {
            self.engine.present(self.picture(label, &["exit"])).await
        }

        fn calls(&self) -> Vec<String> {
            with(self.name, |played| std::mem::take(&mut played.calls))
        }

        fn fails_with(&self, hitches: impl IntoIterator<Item = Hitch>) {
            with(self.name, |played| {
                played.answers.extend(hitches.into_iter().map(Some));
            });
        }

        fn chosen(&self) -> Vec<String> {
            self.heard
                .lock()
                .unwrap()
                .drain(..)
                .map(|happening| match happening {
                    Happening::Chosen(id, _) => id,
                    other => format!("{other:?}"),
                })
                .collect()
        }
    }

    fn row(id: &str) -> TrayRow {
        TrayRow {
            id: id.to_owned(),
            kind: TrayRowKind::Plain,
            label: id.to_owned(),
            shortcut: None,
            enabled: true,
            ticked: false,
            runs: Runs::ShowWindow,
            children: Vec::new(),
        }
    }

    fn later() -> Hitch {
        Hitch::Later(Failure::new(FailureKind::TimedOut, "test.later"))
    }

    fn told() -> Hitch {
        Hitch::Told(Failure::new(FailureKind::NotReady, "test.told"))
    }

    async fn pass(milliseconds: u64) {
        tokio::time::sleep(Duration::from_millis(milliseconds)).await;
    }

    #[tokio::test(start_paused = true)]
    async fn the_same_again_does_not_reach_the_system() {
        let rig = Rig::new("same");
        for _ in 0..3 {
            assert_eq!(rig.present("a").await, Ok(TrayOutcome::Shown));
        }
        assert_eq!(rig.calls(), ["all a"]);
        assert_eq!(rig.present("b").await, Ok(TrayOutcome::Shown));
        assert_eq!(rig.calls(), ["b"]);
    }

    #[tokio::test(start_paused = true)]
    async fn of_a_hundred_at_once_the_first_and_the_last_are_shown() {
        for slow in [Duration::ZERO, Duration::from_millis(300)] {
            let rig = Arc::new(Rig::new("hundred"));
            with("hundred", |played| played.slow = slow);
            let asked: Vec<_> = (0..100)
                .map(|nth| {
                    let rig = rig.clone();
                    tokio::spawn(async move { rig.present(&nth.to_string()).await })
                })
                .collect();
            pass(1).await;
            for asked in asked {
                assert_eq!(asked.await.unwrap(), Ok(TrayOutcome::Shown));
            }
            let calls = rig.calls();
            assert!(calls.last().unwrap().ends_with("99"));
            assert!(calls.len() <= 2, "{calls:?}");
        }
    }

    #[tokio::test(start_paused = true)]
    async fn a_burst_over_many_turns_is_still_two_changes() {
        let rig = Rig::new("burst");
        assert_eq!(rig.present("first").await, Ok(TrayOutcome::Shown));
        for nth in 0..50 {
            let picture = rig.picture(&nth.to_string(), &[]);
            let engine = rig.engine.clone();
            tokio::spawn(async move { engine.present(picture).await });
            tokio::task::yield_now().await;
        }
        pass(100).await;
        assert_eq!(rig.calls(), ["all first", "49"]);
    }

    #[tokio::test(start_paused = true)]
    async fn a_change_is_there_within_a_tenth_of_a_second() {
        let rig = Rig::new("quick");
        rig.present("a").await.unwrap();
        for label in ["b", "c", "d"] {
            let asked = Instant::now();
            rig.present(label).await.unwrap();
            assert!(asked.elapsed() < Duration::from_millis(100));
        }
    }

    #[tokio::test(start_paused = true)]
    async fn what_failed_is_tried_again_by_itself_and_by_the_next_picture() {
        let rig = Rig::new("failed");
        rig.fails_with([later(), later(), later()]);
        assert_eq!(rig.present("a").await, Ok(TrayOutcome::Retrying));
        assert_eq!(rig.calls(), ["all a"]);
        pass(900).await;
        assert!(rig.calls().is_empty());
        // The same picture again, which was never shown.
        assert_eq!(rig.present("a").await, Ok(TrayOutcome::Retrying));
        assert_eq!(rig.calls(), ["all a"]);
        pass(1100).await;
        assert_eq!(rig.calls(), ["all a"]);
        pass(2100).await;
        assert_eq!(rig.calls(), ["all a"]);
        pass(60_000).await;
        assert!(rig.calls().is_empty());
        assert_eq!(rig.present("a").await, Ok(TrayOutcome::Shown));
    }

    #[tokio::test(start_paused = true)]
    async fn a_system_that_will_tell_is_not_asked_until_it_does() {
        let rig = Rig::new("told");
        rig.fails_with([told(), told()]);
        assert_eq!(rig.present("a").await, Ok(TrayOutcome::Retrying));
        rig.calls();
        pass(600_000).await;
        assert!(rig.calls().is_empty());
        rig.engine.desk.lost();
        pass(1).await;
        rig.engine.desk.lost();
        pass(1).await;
        assert_eq!(rig.calls(), ["all a", "all a"]);
    }

    #[tokio::test(start_paused = true)]
    async fn what_the_system_lost_is_put_back_at_once() {
        let rig = Rig::new("lost");
        rig.present("a").await.unwrap();
        rig.calls();
        rig.engine.desk.lost();
        pass(1).await;
        assert_eq!(rig.calls(), ["all a"]);
    }

    #[tokio::test(start_paused = true)]
    async fn an_unreadable_icon_leaves_the_old_menu_to_be_used() {
        let rig = Rig::new("icon");
        rig.present("a").await.unwrap();
        let exit = rig.engine.desk.rows()[0].number;
        let broken = TrayPicture {
            icon_file: "icon/missing".to_owned(),
            ..rig.picture("b", &["other"])
        };
        for _ in 0..2 {
            let failure = rig.engine.present(broken.clone()).await.unwrap_err();
            assert_eq!(failure.code, "tray.icon");
            assert!(failure.detail.contains("icon/missing"));
        }
        rig.engine.desk.choose(exit);
        assert_eq!(rig.chosen(), ["exit"]);
        assert_eq!(rig.calls(), ["all a"]);
    }

    /// Once the numbers went by position, and "exit" in an open menu came to mean
    /// the row that had moved there.
    #[tokio::test(start_paused = true)]
    async fn an_open_menu_means_what_it_shows_whatever_comes_after_it() {
        let rig = Rig::new("open");
        let ids = [
            "show",
            "disconnect",
            "route.global",
            "route.china",
            "pause",
            "exit",
        ];
        let after = [
            "show",
            "recovery",
            "reconnect",
            "abandon",
            "route.china",
            "route.global",
            "pause",
            "exit",
        ];
        rig.engine.present(rig.picture("a", &ids)).await.unwrap();
        let open = rig.engine.desk.rows();
        let mut next = rig.picture("b", &after);
        next.rows[6].enabled = false;
        rig.engine.present(next).await.unwrap();
        for row in open.iter() {
            rig.engine.desk.choose(row.number);
            let still = after.contains(&row.id.as_str()) && row.id != "pause";
            let expected = if still { vec![row.id.clone()] } else { vec![] };
            assert_eq!(rig.chosen(), expected, "{}", row.id);
        }
    }

    #[tokio::test(start_paused = true)]
    async fn while_the_system_fails_the_menu_can_still_be_used() {
        let rig = Rig::new("usable");
        rig.present("a").await.unwrap();
        let exit = rig.engine.desk.rows()[0].number;
        rig.fails_with([later()]);
        assert_eq!(rig.present("b").await, Ok(TrayOutcome::Retrying));
        rig.engine.desk.choose(exit);
        rig.engine.desk.click();
        assert_eq!(rig.chosen(), ["exit", "Clicked"]);
    }

    #[tokio::test(start_paused = true)]
    async fn nothing_brings_it_back_once_it_was_dismissed() {
        let rig = Rig::new("over");
        rig.fails_with([later()]);
        assert_eq!(rig.present("a").await, Ok(TrayOutcome::Retrying));
        let exit = rig.engine.desk.rows()[0].number;
        rig.calls();
        assert!(rig.engine.dismiss().await);
        assert!(with("over", |played| played.removed));
        assert!(rig.engine.dismiss().await);
        assert_eq!(rig.present("b").await, Err(dismissed()));
        rig.engine.set_speed(Some(speed("1")));
        rig.engine.desk.lost();
        rig.engine.desk.choose(exit);
        rig.engine.desk.click();
        pass(600_000).await;
        assert!(rig.calls().is_empty());
        assert!(rig.chosen().is_empty());
    }

    #[tokio::test(start_paused = true)]
    async fn who_asks_just_before_the_end_is_told_of_it() {
        let rig = Arc::new(Rig::new("waiting"));
        with("waiting", |played| played.slow = Duration::from_millis(300));
        let ask = |label: &'static str| {
            let rig = rig.clone();
            tokio::spawn(async move { rig.present(label).await })
        };
        let first = ask("a");
        pass(1).await;
        let second = ask("b");
        pass(1).await;
        assert!(rig.engine.dismiss().await);
        assert_eq!(first.await.unwrap(), Ok(TrayOutcome::Shown));
        assert_eq!(second.await.unwrap(), Err(dismissed()));
        assert_eq!(rig.calls(), ["all a"]);
    }

    #[tokio::test(start_paused = true)]
    async fn leaving_waits_a_second_at_most() {
        let rig = Arc::new(Rig::new("hangs"));
        with("hangs", |played| played.hangs = true);
        let asked = rig.clone();
        tokio::spawn(async move { asked.present("a").await });
        pass(1).await;
        let before = Instant::now();
        assert!(!rig.engine.dismiss().await);
        assert_eq!(before.elapsed(), PARTING);
    }

    #[tokio::test(start_paused = true)]
    async fn without_a_tray_there_is_nothing_to_dismiss() {
        let rig = Rig::new("never");
        assert!(rig.engine.dismiss().await);
        assert_eq!(rig.present("a").await, Err(dismissed()));
        assert!(rig.calls().is_empty());
    }

    fn speed(up: &str) -> TraySpeed {
        TraySpeed {
            up: up.to_owned(),
            down: String::new(),
        }
    }

    #[tokio::test(start_paused = true)]
    async fn of_many_speeds_the_last_one_is_shown_once_a_second() {
        let rig = Rig::new("speed");
        rig.engine.set_speed(Some(speed("early")));
        rig.present("a").await.unwrap();
        assert_eq!(rig.calls(), ["all a"]);
        rig.engine.set_speed(Some(speed("0")));
        pass(1).await;
        for nth in 1..=40 {
            rig.engine.set_speed(Some(speed(&nth.to_string())));
            pass(50).await;
        }
        pass(5000).await;
        let calls = rig.calls();
        assert_eq!(calls.first().unwrap(), "a 0");
        assert_eq!(calls.last().unwrap(), "a 40");
        assert!((3..=4).contains(&calls.len()), "{calls:?}");
        rig.engine.set_speed(Some(speed("40")));
        pass(5000).await;
        assert!(rig.calls().is_empty());
        rig.engine.set_speed(None);
        pass(1).await;
        assert_eq!(rig.calls(), ["a"]);
    }

    #[tokio::test(start_paused = true)]
    async fn rows_without_a_name_of_their_own_are_refused() {
        let rig = Rig::new("names");
        let picture = rig.picture("a", &["one", "one"]);
        let failure = rig.engine.present(picture).await.unwrap_err();
        assert_eq!(failure.code, "tray.row-name");
        assert!(rig.calls().is_empty());
    }
}
