//! Links that came in. Each one stays until the interface has taken care of it, and
//! whoever listens next gets what is left.

use std::collections::VecDeque;
use std::time::{Duration, Instant};

use crate::api::launch::IncomingLink;

const LONGEST: usize = 16 * 1024;
/// A page can call for links without end while nobody takes them.
const MOST_WAITING: usize = 256;
/// A page that calls for the same thing over and over gets it once.
const ONCE: Duration = Duration::from_secs(1);

/// Goes out in place of a link once the system has said what the program was started
/// for. Whether it was the login is not known before.
const START_IS_OVER: u32 = 0;

type Sink = Box<dyn Fn(IncomingLink) -> bool + Send>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    NotOurs,
    TooLong,
    Malformed,
    TooMany,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Taken {
    /// By its number. One that is still waiting keeps the number it has.
    Waiting(u32),
    /// The same as a moment ago.
    Repeated,
    Refused(Refusal),
}

/// Whether there is an interface to take the links.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Audience {
    NotYet,
    There,
    /// It has stopped listening for good, because the program is on its way out.
    Gone,
}

pub struct Book {
    waiting: VecDeque<IncomingLink>,
    recent: VecDeque<(String, Instant)>,
    last: u32,
    sink: Option<Sink>,
    audience: Audience,
    is_starting: bool,
}

impl Book {
    pub const fn new() -> Self {
        Self {
            waiting: VecDeque::new(),
            recent: VecDeque::new(),
            last: 0,
            sink: None,
            audience: Audience::NotYet,
            is_starting: false,
        }
    }

    #[cfg(any(target_os = "macos", test))]
    pub fn start_begins(&mut self) {
        self.is_starting = true;
    }

    #[cfg(any(target_os = "macos", test))]
    pub fn start_is_over(&mut self) {
        self.is_starting = false;
        self.send(start_is_over());
    }

    pub fn take(&mut self, link: &str, schemes: &[&str], now: Instant) -> Taken {
        if let Some(refusal) = refusal(link, schemes) {
            return Taken::Refused(refusal);
        }
        self.recent
            .retain(|(_, at)| now.saturating_duration_since(*at) < ONCE);
        let meaning = meaning(link);
        if let Some((_, at)) = self.recent.iter_mut().find(|(other, _)| *other == meaning) {
            *at = now;
            return Taken::Repeated;
        }
        let same = self
            .waiting
            .iter()
            .find(|waiting| self::meaning(&waiting.url) == meaning);
        let id = match same {
            Some(waiting) => waiting.id,
            None if self.waiting.len() >= MOST_WAITING => {
                return Taken::Refused(Refusal::TooMany);
            }
            None => {
                self.last = self.last.wrapping_add(1).max(1);
                self.waiting.push_back(IncomingLink {
                    id: self.last,
                    url: link.to_owned(),
                });
                self.last
            }
        };
        self.recent.push_back((meaning.to_owned(), now));
        Taken::Waiting(id)
    }

    /// Hands a link on if somebody is there. One that came before goes out again: it
    /// was asked for again, and the first try may have failed.
    pub fn hand_on(&mut self, id: u32) {
        if let Some(link) = self.waiting.iter().find(|link| link.id == id) {
            self.send(link.clone());
        }
    }

    fn send(&mut self, link: IncomingLink) {
        if self.sink.as_ref().is_some_and(|sink| !sink(link)) {
            self.sink = None;
        }
    }

    pub fn accept(&mut self, id: u32) {
        self.waiting.retain(|link| link.id != id);
    }

    pub fn listen(&mut self, sink: Sink) {
        self.audience = Audience::There;
        for link in &self.waiting {
            if !sink(link.clone()) {
                return;
            }
        }
        if self.is_starting || sink(start_is_over()) {
            self.sink = Some(sink);
        }
    }

    pub fn leave(&mut self) {
        self.audience = Audience::Gone;
        self.sink = None;
    }

    #[cfg(any(windows, test))]
    pub fn audience(&self) -> Audience {
        self.audience
    }

    /// What another Myntra is to have instead.
    #[cfg(any(target_os = "macos", test))]
    pub fn waiting(&self) -> Vec<String> {
        self.waiting.iter().map(|link| link.url.clone()).collect()
    }
}

fn start_is_over() -> IncomingLink {
    IncomingLink {
        id: START_IS_OVER,
        url: String::new(),
    }
}

fn refusal(link: &str, schemes: &[&str]) -> Option<Refusal> {
    let is_ours = link.split_once("://").is_some_and(|(scheme, _)| {
        schemes
            .iter()
            .any(|own| own.eq_ignore_ascii_case(scheme.trim_start()))
    });
    if !is_ours {
        Some(Refusal::NotOurs)
    } else if link.len() > LONGEST {
        Some(Refusal::TooLong)
    } else if link
        .chars()
        .any(|char| char.is_control() || char == '\u{fffd}')
    {
        Some(Refusal::Malformed)
    } else {
        None
    }
}

/// What two links that ask for the same have in common. Of a request to pair nothing
/// is ever read but that it is one.
fn meaning(link: &str) -> &str {
    let rest = link.split_once("://").map_or(link, |(_, rest)| rest);
    let action = rest.split(['?', '#', '/']).next().unwrap_or_default();
    if action.eq_ignore_ascii_case("pair") {
        "pair"
    } else {
        link
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    const OURS: &[&str] = &["myntra-stage"];

    fn link(rest: &str) -> String {
        format!("myntra-stage://{rest}")
    }

    fn take(book: &mut Book, rest: &str, now: Instant) -> Taken {
        book.take(&link(rest), OURS, now)
    }

    /// Writes down what it hears, for as long as the switch is on.
    fn hear(book: &mut Book) -> (Arc<Mutex<Vec<String>>>, Arc<Mutex<bool>>) {
        let heard = Arc::new(Mutex::new(Vec::new()));
        let open = Arc::new(Mutex::new(true));
        let (into, still) = (heard.clone(), open.clone());
        book.listen(Box::new(move |link| {
            let open = *still.lock().unwrap();
            if open && link.id != START_IS_OVER {
                into.lock().unwrap().push(link.url);
            }
            open
        }));
        (heard, open)
    }

    #[test]
    fn links_wait_in_order_until_each_is_accepted() {
        let mut book = Book::new();
        let now = Instant::now();
        for (at, rest) in ["a", "b", "c"].into_iter().enumerate() {
            assert_eq!(take(&mut book, rest, now), Taken::Waiting(at as u32 + 1));
        }
        let (heard, _) = hear(&mut book);
        assert_eq!(*heard.lock().unwrap(), [link("a"), link("b"), link("c")]);
        book.accept(2);
        book.accept(2);
        let (heard, _) = hear(&mut book);
        assert_eq!(*heard.lock().unwrap(), [link("a"), link("c")]);
    }

    #[test]
    fn the_last_listener_hears_what_follows() {
        let mut book = Book::new();
        let now = Instant::now();
        let (before, _) = hear(&mut book);
        let (after, _) = hear(&mut book);
        let Taken::Waiting(id) = take(&mut book, "a", now) else {
            panic!("refused");
        };
        book.hand_on(id);
        assert!(before.lock().unwrap().is_empty());
        assert_eq!(*after.lock().unwrap(), [link("a")]);
    }

    #[test]
    fn a_listener_that_went_away_loses_nothing() {
        let mut book = Book::new();
        let now = Instant::now();
        let (_, open) = hear(&mut book);
        *open.lock().unwrap() = false;
        take(&mut book, "a", now);
        book.hand_on(1);
        let (heard, _) = hear(&mut book);
        assert_eq!(*heard.lock().unwrap(), [link("a")]);
    }

    #[test]
    fn the_same_link_within_a_second_counts_once() {
        let mut book = Book::new();
        let now = Instant::now();
        let after = |milliseconds| now + Duration::from_millis(milliseconds);
        assert_eq!(take(&mut book, "add?url=1", now), Taken::Waiting(1));
        book.accept(1);
        assert_eq!(take(&mut book, "add?url=1", after(400)), Taken::Repeated);
        assert_eq!(take(&mut book, "add?url=2", after(400)), Taken::Waiting(2));
        // Counted from the last time, so a page that never stops gets it once.
        assert_eq!(take(&mut book, "add?url=1", after(1300)), Taken::Repeated);
        assert_eq!(take(&mut book, "add?url=1", after(2400)), Taken::Waiting(3));
    }

    #[test]
    fn requests_to_pair_are_all_the_same() {
        let mut book = Book::new();
        let now = Instant::now();
        assert_eq!(take(&mut book, "pair?code=1", now), Taken::Waiting(1));
        assert_eq!(take(&mut book, "PAIR/2", now), Taken::Repeated);
        let later = now + Duration::from_secs(5);
        assert_eq!(take(&mut book, "pair#3", later), Taken::Waiting(1));
        assert_eq!(book.waiting().len(), 1);
    }

    #[test]
    fn a_link_asked_for_again_goes_out_again_without_becoming_two() {
        let mut book = Book::new();
        let now = Instant::now();
        let (heard, _) = hear(&mut book);
        for seconds in [0, 2, 4] {
            let Taken::Waiting(id) = take(&mut book, "a", now + Duration::from_secs(seconds))
            else {
                panic!("refused");
            };
            assert_eq!(id, 1);
            book.hand_on(id);
        }
        assert_eq!(heard.lock().unwrap().len(), 3);
        assert_eq!(book.waiting().len(), 1);
    }

    #[test]
    fn what_is_no_link_of_ours_is_refused() {
        let mut book = Book::new();
        let now = Instant::now();
        let long = link(&"k".repeat(LONGEST));
        for (text, refusal) in [
            ("--started-at-login", Refusal::NotOurs),
            ("clash://pair", Refusal::NotOurs),
            ("myntra-stage:pair", Refusal::NotOurs),
            ("://pair", Refusal::NotOurs),
            ("", Refusal::NotOurs),
            (long.as_str(), Refusal::TooLong),
            ("myntra-stage://a\nmore", Refusal::Malformed),
            ("myntra-stage://\u{fffd}", Refusal::Malformed),
        ] {
            assert_eq!(book.take(text, OURS, now), Taken::Refused(refusal));
        }
        let longest = link(&"k".repeat(LONGEST - link("").len()));
        assert_eq!(book.take(&longest, OURS, now), Taken::Waiting(1));
        assert_eq!(
            book.take("MYNTRA-Stage://pair", OURS, now),
            Taken::Waiting(2)
        );
    }

    #[test]
    fn a_flood_ends_somewhere_and_leaves_what_came_first() {
        let mut book = Book::new();
        let now = Instant::now();
        for count in 0..MOST_WAITING {
            assert!(matches!(
                take(&mut book, &count.to_string(), now),
                Taken::Waiting(_)
            ));
        }
        assert_eq!(
            take(&mut book, "more", now),
            Taken::Refused(Refusal::TooMany)
        );
        book.accept(1);
        assert!(matches!(take(&mut book, "more", now), Taken::Waiting(_)));
    }

    #[test]
    fn every_listener_hears_once_that_the_start_is_over() {
        fn count(book: &mut Book) -> Arc<Mutex<Vec<u32>>> {
            let heard = Arc::new(Mutex::new(Vec::new()));
            let into = heard.clone();
            book.listen(Box::new(move |link| {
                into.lock().unwrap().push(link.id);
                true
            }));
            heard
        }
        let mut book = Book::new();
        assert_eq!(*count(&mut book).lock().unwrap(), [START_IS_OVER]);

        let mut book = Book::new();
        book.start_begins();
        take(&mut book, "a", Instant::now());
        let early = count(&mut book);
        assert_eq!(*early.lock().unwrap(), [1]);
        book.start_is_over();
        assert_eq!(*early.lock().unwrap(), [1, START_IS_OVER]);
        assert_eq!(*count(&mut book).lock().unwrap(), [1, START_IS_OVER]);
    }

    #[test]
    fn nobody_is_there_any_more_once_the_interface_left() {
        let mut book = Book::new();
        assert_eq!(book.audience(), Audience::NotYet);
        let (heard, _) = hear(&mut book);
        assert_eq!(book.audience(), Audience::There);
        book.leave();
        assert_eq!(book.audience(), Audience::Gone);
        take(&mut book, "a", Instant::now());
        book.hand_on(1);
        assert!(heard.lock().unwrap().is_empty());
        hear(&mut book);
        assert_eq!(book.audience(), Audience::There);
    }
}
