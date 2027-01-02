use std::cell::RefCell;
use std::rc::Rc;

use super::super::rules::{Display, Point, SMALLEST};
use super::*;

/// A system that does what it is told at once, and notes it down.
struct Desk {
    now: Cell<Glance>,
    displays: RefCell<Vec<Display>>,
    done: RefCell<Vec<&'static str>>,
    /// The one in front does not give way, as a game in full screen does not.
    keeps_focus: Cell<bool>,
    is_held: Cell<bool>,
    fails: Cell<bool>,
    /// What goes by until the window is up, on the clock of the room.
    raising_takes: Cell<Duration>,
    clock: Rc<Cell<Instant>>,
}

impl Desk {
    fn new(clock: Rc<Cell<Instant>>) -> Self {
        let area = Frame::new(0.0, 0.0, 1600.0, 1000.0);
        Self {
            now: Cell::new(Glance {
                frame: Frame::new(0.0, 0.0, 400.0, 400.0),
                units: 1.0,
                scale: 2.0,
                ..Glance::default()
            }),
            displays: RefCell::new(vec![Display {
                area,
                work_area: area,
                units: 1.0,
                scale: 2.0,
                is_main: true,
            }]),
            done: RefCell::default(),
            keeps_focus: Cell::new(false),
            is_held: Cell::new(false),
            fails: Cell::new(false),
            raising_takes: Cell::default(),
            clock,
        }
    }

    fn change(&self, done: &'static str, change: impl FnOnce(&mut Glance)) {
        self.done.borrow_mut().push(done);
        let mut now = self.now.get();
        change(&mut now);
        self.now.set(now);
    }

    fn done(&self) -> Vec<&'static str> {
        self.done.take()
    }
}

impl System for Desk {
    const SAVES_SCALE: bool = false;
    const TITLE: f64 = 28.0;
    const FORGETS_WHEN_HIDDEN: bool = false;

    fn glance(&self) -> Glance {
        self.now.get()
    }

    fn displays(&self) -> Vec<Display> {
        self.displays.borrow().clone()
    }

    fn pointer(&self) -> Option<Point> {
        None
    }

    fn can_position(&self) -> bool {
        true
    }

    fn can_pin(&self) -> bool {
        true
    }

    fn is_held(&self) -> bool {
        self.is_held.get()
    }

    fn dress(&self, dress: Dress) {
        let name = match dress {
            Dress::Own => "own title bar",
            Dress::System => "title bar of the system",
        };
        self.done.borrow_mut().push(name);
    }

    fn set_title(&self, _title: &str) {}

    fn set_look(&self, _look: WindowLook) {}

    fn place(&self, frame: Frame) {
        self.change("place", |now| now.frame = frame);
    }

    fn raise(&self, maximized: bool) -> Result<(), Failure> {
        if self.fails.get() {
            return Err(Failure::new(FailureKind::Denied, "window.show"));
        }
        self.clock.set(self.clock.get() + self.raising_takes.get());
        self.change("raise", |now| {
            now.visible = true;
            now.minimized = false;
            now.maximized |= maximized;
            now.focused = !self.keeps_focus.get();
        });
        Ok(())
    }

    fn conceal(&self) -> Result<(), Failure> {
        self.change("conceal", |now| {
            (now.visible, now.minimized, now.focused) = (false, false, false);
        });
        Ok(())
    }

    fn minimize(&self) -> Result<(), Failure> {
        self.change("minimize", |now| {
            (now.minimized, now.focused) = (true, false);
        });
        Ok(())
    }

    fn surface(&self) -> Result<(), Failure> {
        self.change("surface", |now| {
            (now.visible, now.minimized) = (true, true);
        });
        Ok(())
    }

    fn maximize(&self) -> Result<(), Failure> {
        self.change("maximize", |now| {
            now.maximized = true;
            now.frame = Frame::new(0.0, 0.0, 1600.0, 1000.0);
        });
        Ok(())
    }

    fn restore(&self, frame: Frame) -> Result<(), Failure> {
        self.change("restore", |now| {
            (now.maximized, now.frame) = (false, frame);
        });
        Ok(())
    }

    fn leave_full_screen(&self) -> Result<(), Failure> {
        self.change("leave full screen", |now| now.full_screen = false);
        Ok(())
    }

    fn set_pinned(&self, pinned: bool) -> Result<(), Failure> {
        self.change("pin", |now| now.pinned = pinned);
        Ok(())
    }

    fn watch_screen(&self) {
        self.done.borrow_mut().push("watch the screen");
    }

    fn end(&self) {
        self.done.borrow_mut().push("end");
    }
}

struct Room {
    news: RefCell<Vec<News>>,
    now: Rc<Cell<Instant>>,
    minimizes: Cell<bool>,
    rests: Cell<u32>,
}

impl Around for Room {
    fn tell(&self, news: News) {
        self.news.borrow_mut().push(news);
    }

    fn hides_by_minimizing(&self) -> bool {
        self.minimizes.get()
    }

    fn now(&self) -> Instant {
        self.now.get()
    }

    fn rest(&self) {
        self.rests.set(self.rests.get() + 1);
    }
}

type Window = Controller<Desk, Room>;

const MINE: Frame = Frame::new(100.0, 50.0, 800.0, 600.0);

fn setup(placement: Option<Placement>) -> WindowSetup {
    WindowSetup {
        title: "Myntra".into(),
        placement,
        look: WindowLook {
            background: 0xff00_0000,
            dark: true,
        },
        failure_page: false,
    }
}

fn saved(frame: Frame, maximized: bool) -> Placement {
    Placement {
        left: Some(frame.left),
        top: Some(frame.top),
        width: frame.width,
        height: frame.height,
        scale: None,
        maximized,
    }
}

fn closed() -> Window {
    let clock = Rc::new(Cell::new(Instant::now()));
    Controller::new(
        Desk::new(Rc::clone(&clock)),
        Room {
            news: RefCell::default(),
            now: clock,
            minimizes: Cell::new(false),
            rests: Cell::new(0),
        },
    )
}

fn open(placement: Option<Placement>) -> Window {
    let window = closed();
    window.open(&setup(placement)).unwrap();
    window.system.done();
    window.around.news.take();
    window
}

fn shown() -> Window {
    let window = open(Some(saved(MINE, false)));
    window.show().unwrap();
    window.pass(RAISING);
    window.system.done();
    window.around.news.take();
    window
}

impl Window {
    fn states(&self) -> Vec<WindowState> {
        let news = self.around.news.take();
        let states = news.into_iter().filter_map(|news| match news {
            News::State(state) => Some(state),
            _ => None,
        });
        states.collect()
    }

    fn placements(&self) -> Vec<Placement> {
        let news = self.around.news.take();
        let placements = news.into_iter().filter_map(|news| match news {
            News::Placement(placement) => Some(placement),
            _ => None,
        });
        placements.collect()
    }

    fn pass(&self, time: Duration) {
        self.around.now.set(self.around.now.get() + time);
    }

    /// As when somebody else does it.
    fn happens(&self, change: impl FnOnce(&mut Glance)) {
        self.system.change("happens", change);
        self.system.done();
        self.look_again();
    }
}

#[test]
fn nothing_works_before_it_is_open() {
    let window = closed();
    for answer in [window.show(), window.hide(), window.toggle()] {
        assert_eq!(answer.unwrap_err().kind, FailureKind::NotReady);
    }
    window.look_again();
    window.before_quitting();
    assert!(window.around.news.take().is_empty());
}

#[test]
fn it_opens_hidden_where_it_was_and_says_so() {
    let window = closed();
    let opening = window.open(&setup(Some(saved(MINE, false)))).unwrap();
    assert!(!opening.state.visible);
    assert_eq!(opening.state.bounds, MINE.to_area(1.0));
    assert_eq!(opening.state.revision, 1);
    assert_eq!(
        window.system.done(),
        ["own title bar", "place", "watch the screen"]
    );
    let news = window.around.news.take();
    assert!(matches!(news[..], [News::Ready, News::State(_)]));
}

#[test]
fn an_interface_that_starts_over_finds_the_window_as_it_is() {
    let window = shown();
    window.happens(|now| now.frame.left = 300.0);
    window.system.done();
    let opening = window.open(&setup(Some(saved(MINE, false)))).unwrap();
    assert!(opening.state.visible);
    assert_eq!(opening.state.bounds.left, 300.0);
    assert_eq!(window.system.done(), ["own title bar"]);
}

#[test]
fn whoever_called_before_it_was_there_is_not_forgotten() {
    let window = closed();
    window.bring_to_front();
    assert!(window.system.done().is_empty());
    let opening = window.open(&setup(None)).unwrap();
    assert!(opening.state.visible);
}

#[test]
fn a_page_that_says_what_went_wrong_shows_itself_and_can_be_closed() {
    let window = closed();
    let page = WindowSetup {
        failure_page: true,
        ..setup(Some(saved(MINE, true)))
    };
    let opening = window.open(&page).unwrap();
    assert!(opening.state.visible && !opening.state.maximized);
    assert_eq!(opening.state.bounds.width, FAILURE_SIZE.width);
    assert!(window.system.done().contains(&"title bar of the system"));
    window.around.news.take();
    window.close_asked();
    assert_eq!(window.system.done(), ["end"]);
    assert!(window.around.news.take().is_empty());
}

#[test]
fn the_close_button_only_asks() {
    let window = shown();
    window.close_asked();
    assert_eq!(window.around.news.take(), [News::CloseAsked]);
    assert!(window.system.done().is_empty());
}

#[test]
fn a_covered_or_minimized_window_takes_one_press_to_come_back() {
    for minimized in [false, true] {
        let window = shown();
        window.happens(|now| (now.focused, now.minimized) = (false, minimized));
        window.toggle().unwrap();
        assert_eq!(window.system.done(), ["raise"]);
        assert!(window.glance().focused);
    }
}

/// The shortcut alone is enough to bring it and to send it away, as often as it is
/// pressed, whether or not the system gives the window the keyboard.
#[test]
fn a_toggle_comes_and_goes_without_fail() {
    for keeps_focus in [false, true] {
        let window = open(Some(saved(MINE, false)));
        window.system.keeps_focus.set(keeps_focus);
        for _ in 0..3 {
            window.toggle().unwrap();
            assert!(window.glance().visible);
            window.pass(Duration::from_millis(100));
            window.toggle().unwrap();
            assert!(!window.glance().visible);
            window.pass(Duration::from_millis(100));
        }
    }
}

#[test]
fn a_system_that_takes_long_to_show_it_does_not_swallow_the_next_toggle() {
    let window = open(Some(saved(MINE, false)));
    window.system.keeps_focus.set(true);
    window.system.raising_takes.set(RAISING * 2);
    window.toggle().unwrap();
    window.toggle().unwrap();
    assert_eq!(window.system.done(), ["raise", "conceal"]);
}

/// A Mac tells late that the window before the last press has lost the keyboard.
#[test]
fn a_keyboard_that_comes_and_goes_does_not_swallow_the_next_toggle() {
    let window = shown();
    window.toggle().unwrap();
    window.toggle().unwrap();
    assert!(window.glance().focused);
    window.happens(|now| now.focused = false);
    window.toggle().unwrap();
    assert!(!window.glance().visible);
}

#[test]
fn a_window_that_did_not_get_the_keyboard_in_time_is_asked_again() {
    let window = open(Some(saved(MINE, false)));
    window.system.keeps_focus.set(true);
    window.toggle().unwrap();
    window.pass(RAISING);
    window.system.done();
    window.toggle().unwrap();
    assert_eq!(window.system.done(), ["raise"]);
}

#[test]
fn a_failed_show_is_told_and_not_remembered() {
    let window = open(None);
    window.system.fails.set(true);
    assert_eq!(window.show().unwrap_err().code, "window.show");
    window.system.fails.set(false);
    window.toggle().unwrap();
    assert!(window.glance().visible);
}

#[test]
fn without_a_tray_it_goes_to_the_taskbar_instead() {
    let window = shown();
    window.around.minimizes.set(true);
    window.hide().unwrap();
    assert_eq!(window.system.done(), ["minimize"]);
}

#[test]
fn a_window_that_starts_hidden_does_not_need_a_tray_yet() {
    let window = open(None);
    window.around.minimizes.set(true);
    window.hide().unwrap();
    assert_eq!(window.system.done(), ["conceal"]);
}

#[test]
fn a_hidden_window_comes_up_minimized_when_the_tray_is_gone() {
    let window = open(None);
    window.surface();
    assert_eq!(window.system.done(), ["surface"]);
    let states = window.states();
    assert!(states[0].visible && states[0].minimized);
    window.surface();
    assert!(window.system.done().is_empty(), "it is not hidden any more");
}

#[test]
fn a_hidden_window_that_something_moved_comes_back_to_its_place() {
    let window = shown();
    window.hide().unwrap();
    window.happens(|now| now.frame = Frame::new(-20000.0, 0.0, 380.0, 400.0));
    window.show().unwrap();
    assert_eq!(window.glance().frame, MINE);
    window.hide().unwrap();
    window.system.done();
    window.show().unwrap();
    assert_eq!(window.system.done(), ["raise"], "it is there already");
}

#[test]
fn a_window_whose_display_went_away_while_it_was_hidden_can_be_seen() {
    let window = shown();
    window.happens(|now| now.frame = Frame::new(2000.0, 100.0, 800.0, 600.0));
    window.hide().unwrap();
    window.happens(|now| now.frame = Frame::new(1500.0, 100.0, 800.0, 600.0));
    window.show().unwrap();
    assert_eq!(
        window.glance().frame,
        Frame::new(400.0, 200.0, 800.0, 600.0)
    );
}

#[test]
fn it_opens_maximized_as_it_was_left_and_goes_back_to_the_size_before() {
    let window = open(Some(saved(MINE, true)));
    assert!(window.told.get().unwrap().maximized);
    window.show().unwrap();
    assert!(window.system.glance().maximized);
    assert!(window.states().last().unwrap().maximized);
    window.toggle_maximized().unwrap();
    assert_eq!(window.glance().frame, MINE);
    assert!(!window.states().last().unwrap().maximized);
}

#[test]
fn a_maximized_window_is_saved_with_the_size_it_goes_back_to() {
    let window = shown();
    window.toggle_maximized().unwrap();
    window.hide().unwrap();
    assert_eq!(window.placements().last(), Some(&saved(MINE, true)));
}

#[test]
fn a_move_is_saved_once_it_rests() {
    let window = shown();
    for step in 1..=5 {
        window.happens(|now| now.frame.left += f64::from(step));
        window.pass(Duration::from_millis(50));
    }
    assert!(window.around.news.take().is_empty());
    assert_eq!(window.around.rests.get(), 1, "one wait for the whole move");
    let left = window.rested().unwrap();
    assert_eq!(left, REST - Duration::from_millis(50));
    window.pass(left);
    assert_eq!(window.rested(), None);
    let news = window.around.news.take();
    let moved = Frame {
        left: MINE.left + 15.0,
        ..MINE
    };
    assert!(
        matches!(news[..], [News::State(state), News::Placement(placement)]
        if state.bounds == moved.to_area(1.0) && placement == saved(moved, false))
    );
}

#[test]
fn a_system_that_says_when_it_is_let_go_needs_no_timer() {
    let window = shown();
    window.system.is_held.set(true);
    window.happens(|now| now.frame.left = 300.0);
    window.pass(Duration::from_secs(5));
    window.happens(|now| now.frame.left = 400.0);
    assert_eq!(window.around.rests.get(), 0);
    window.system.is_held.set(false);
    window.let_go();
    assert_eq!(window.placements()[0].left, Some(400.0));
}

#[test]
fn a_window_that_comes_to_rest_where_it_was_is_not_saved_again() {
    let window = shown();
    window.happens(|now| now.frame.left = 300.0);
    window.pass(REST);
    window.rested();
    window.around.news.take();
    window.happens(|now| now.frame.left = 301.0);
    window.happens(|now| now.frame.left = 300.0);
    window.pass(REST);
    window.rested();
    assert!(window.placements().is_empty());
}

#[test]
fn hiding_and_minimizing_save_at_once() {
    let window = shown();
    window.happens(|now| now.frame.left = 300.0);
    window.hide().unwrap();
    assert_eq!(window.placements()[0].left, Some(300.0));
    window.show().unwrap();
    window.around.news.take();
    window.happens(|now| now.minimized = true);
    assert_eq!(window.placements().len(), 1);
}

#[test]
fn the_same_state_is_not_told_twice() {
    let window = shown();
    for _ in 0..3 {
        window.look_again();
    }
    assert!(window.around.news.take().is_empty());
    window.happens(|now| now.focused = false);
    window.happens(|now| now.focused = false);
    let states = window.states();
    assert_eq!(states.len(), 1);
    window.happens(|now| now.focused = true);
    assert_eq!(window.states()[0].revision, states[0].revision + 1);
}

#[test]
fn a_screen_nobody_sees_is_told() {
    let window = shown();
    window.darken(Dark::Locked, true);
    window.darken(Dark::Asleep, true);
    window.darken(Dark::Locked, false);
    window.darken(Dark::Asleep, false);
    let dark: Vec<_> = window
        .states()
        .iter()
        .map(|state| state.screen_dark)
        .collect();
    assert_eq!(dark, [true, false]);
}

#[test]
fn pinning_says_what_came_of_it() {
    let window = shown();
    assert_eq!(window.set_pinned(true), Ok(true));
    assert_eq!(window.system.done(), ["pin"]);
    assert_eq!(window.set_pinned(true), Ok(true));
    assert!(window.system.done().is_empty());
}

#[test]
fn before_it_leaves_it_says_where_it_was() {
    let window = shown();
    window.before_quitting();
    assert_eq!(window.placements(), [saved(MINE, false)]);
    assert_eq!(window.placement_now().unwrap(), Some(saved(MINE, false)));
}

#[test]
fn it_is_never_smaller_than_it_can_be() {
    let window = open(Some(saved(Frame::new(5.0, 5.0, 10.0, 10.0), false)));
    let size = window.glance().frame.size();
    assert_eq!(size, SMALLEST);
}
