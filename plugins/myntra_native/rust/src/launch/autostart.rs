//! When the entry that starts Myntra at login is written, and when it is left alone.

use crate::api::launch::{AutostartStatus, AutostartWish};

/// What the system has.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[cfg_attr(target_os = "macos", allow(dead_code))]
pub enum Entry {
    Absent,
    /// Starts just what it would if it were written now.
    Current,
    /// From an older version, or from where the program was before.
    Outdated,
    /// The user did that, in the settings of the system.
    TurnedOff,
    /// macOS waits for the user to allow it, or the user has forbidden it.
    Unapproved,
    Unsupported,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Step {
    Leave,
    Write(bool),
}

impl Entry {
    pub fn is(self, enabled: bool) -> bool {
        match self {
            Self::Current | Self::Unapproved => enabled,
            Self::Absent => !enabled,
            Self::Outdated | Self::TurnedOff | Self::Unsupported => false,
        }
    }
}

impl From<Entry> for AutostartStatus {
    fn from(entry: Entry) -> Self {
        match entry {
            Entry::Absent => Self::Disabled,
            Entry::Current | Entry::Outdated => Self::Enabled,
            Entry::TurnedOff => Self::TurnedOffBySystem,
            Entry::Unapproved => Self::NeedsApproval,
            Entry::Unsupported => Self::Unsupported,
        }
    }
}

/// An entry that is gone was lost in an update when the version is another one, and is
/// written once more. Under the same version the user took it away.
pub fn at_start(wish: &AutostartWish, entry: Entry) -> Step {
    let was_written_by_this = wish.last_written_version.as_ref() == Some(&wish.version);
    match entry {
        Entry::Unsupported => Step::Leave,
        Entry::Absent if !wish.enabled || was_written_by_this => Step::Leave,
        Entry::Absent | Entry::Outdated => Step::Write(wish.enabled),
        Entry::Current | Entry::TurnedOff | Entry::Unapproved if wish.enabled => Step::Leave,
        // Turned off in Myntra, where the entry could not be taken away at the time.
        Entry::Current | Entry::TurnedOff | Entry::Unapproved => Step::Write(false),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn step(enabled: bool, last_written: Option<&str>, entry: Entry) -> Step {
        let wish = AutostartWish {
            enabled,
            version: "6.0.0".to_owned(),
            last_written_version: last_written.map(str::to_owned),
        };
        at_start(&wish, entry)
    }

    #[test]
    fn every_state_has_its_step_at_the_start() {
        use Entry::*;
        for (entry, wanted, unwanted) in [
            (Absent, Step::Write(true), Step::Leave),
            (Current, Step::Leave, Step::Write(false)),
            (Outdated, Step::Write(true), Step::Write(false)),
            (TurnedOff, Step::Leave, Step::Write(false)),
            (Unapproved, Step::Leave, Step::Write(false)),
            (Unsupported, Step::Leave, Step::Leave),
        ] {
            assert_eq!(step(true, None, entry), wanted, "{entry:?}");
            assert_eq!(step(false, None, entry), unwanted, "{entry:?}");
        }
    }

    #[test]
    fn an_entry_the_user_took_away_stays_away_until_an_update() {
        assert_eq!(step(true, Some("6.0.0"), Entry::Absent), Step::Leave);
        assert_eq!(step(true, Some("5.2.0"), Entry::Absent), Step::Write(true));
        // Under the same version it still follows a program that has moved.
        assert_eq!(
            step(true, Some("6.0.0"), Entry::Outdated),
            Step::Write(true)
        );
    }

    #[test]
    fn what_the_user_turned_off_is_never_turned_on_at_the_start() {
        for last_written in [None, Some("5.2.0"), Some("6.0.0")] {
            for entry in [Entry::TurnedOff, Entry::Unapproved] {
                assert_eq!(step(true, last_written, entry), Step::Leave);
            }
        }
    }

    #[test]
    fn the_settings_show_what_the_system_has() {
        let status = AutostartStatus::from;
        assert_eq!(status(Entry::Absent), AutostartStatus::Disabled);
        assert_eq!(status(Entry::Outdated), AutostartStatus::Enabled);
        assert_eq!(status(Entry::TurnedOff), AutostartStatus::TurnedOffBySystem);
        assert!(!Entry::TurnedOff.is(true) && !Entry::TurnedOff.is(false));
        assert!(Entry::Unapproved.is(true) && Entry::Absent.is(false));
    }
}
