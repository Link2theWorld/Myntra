use std::time::{Duration, Instant};

/// The Dock leaves an icon behind that comes and goes faster than this.
const DOCK_MINIMUM: Duration = Duration::from_secs(1);

/// When the icon in the Dock may go: never sooner than a second after it came.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct DockIcon {
    since: Option<Instant>,
    is_wanted: bool,
}

impl DockIcon {
    pub fn show(&mut self, now: Instant) {
        self.is_wanted = true;
        self.since.get_or_insert(now);
    }

    /// How long to wait before asking [`DockIcon::take_away`].
    pub fn hide(&mut self, now: Instant) -> Duration {
        self.is_wanted = false;
        self.since.map_or(Duration::ZERO, |since| {
            DOCK_MINIMUM.saturating_sub(now.duration_since(since))
        })
    }

    /// False when the window came back meanwhile.
    pub fn take_away(&mut self, now: Instant) -> bool {
        let is_due = !self.is_wanted
            && self
                .since
                .is_none_or(|since| now.duration_since(since) >= DOCK_MINIMUM);
        if is_due {
            self.since = None;
        }
        is_due
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const fn ms(time: u64) -> Duration {
        Duration::from_millis(time)
    }

    #[test]
    fn an_icon_that_has_just_come_stays_for_a_second() {
        let start = Instant::now();
        let mut dock = DockIcon::default();
        dock.show(start);
        assert_eq!(dock.hide(start + ms(200)), ms(800));
        assert!(!dock.take_away(start + ms(999)));
        assert!(dock.take_away(start + ms(1000)));
    }

    #[test]
    fn a_window_that_came_back_keeps_its_icon() {
        let start = Instant::now();
        let mut dock = DockIcon::default();
        dock.show(start);
        dock.hide(start + ms(200));
        dock.show(start + ms(400));
        assert!(!dock.take_away(start + ms(1200)));
        assert_eq!(dock.hide(start + ms(5000)), Duration::ZERO);
        assert!(dock.take_away(start + ms(5000)));
    }

    #[test]
    fn fifty_quick_turns_end_without_an_icon() {
        let start = Instant::now();
        let mut dock = DockIcon::default();
        let mut due = Vec::new();
        for turn in 0..50 {
            let at = start + ms(turn * 400);
            dock.show(at);
            let hidden = at + ms(200);
            due.push(hidden + dock.hide(hidden));
            due.retain(|&due| due > hidden + ms(200) || !dock.take_away(due));
        }
        let last = due.pop().unwrap();
        assert!(dock.take_away(last));
    }

    #[test]
    fn a_program_that_starts_hidden_loses_its_icon_at_once() {
        let now = Instant::now();
        let mut dock = DockIcon::default();
        assert_eq!(dock.hide(now), Duration::ZERO);
        assert!(dock.take_away(now));
    }
}
