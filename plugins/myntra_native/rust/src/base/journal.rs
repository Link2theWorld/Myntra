//! The `log` crate carries every line; the interface writes them to its log file.

use log::{Level, LevelFilter, Metadata, Record};

use super::{Outlet, Unheard};
use crate::api::common::LogLine;

/// What happens before the interface listens, a crash recovery for one, is worth
/// reading later.
const WAITING_LINES: usize = 200;
const OWN: &str = "myntra_native";

static LINES: Outlet<LogLine> = Outlet::new(Unheard::Kept(WAITING_LINES));

struct Journal;

impl log::Log for Journal {
    fn enabled(&self, metadata: &Metadata<'_>) -> bool {
        block_of(metadata.target()).is_some()
    }

    fn log(&self, record: &Record<'_>) {
        if let Some(block) = block_of(record.target()) {
            LINES.emit(LogLine {
                level: match record.level() {
                    Level::Error => 4,
                    Level::Warn => 3,
                    Level::Info => 2,
                    Level::Debug => 1,
                    Level::Trace => 0,
                },
                block: block.to_owned(),
                text: record.args().to_string(),
            });
        }
    }

    fn flush(&self) {}
}

/// Safe to repeat.
pub fn install() {
    static JOURNAL: Journal = Journal;
    if log::set_logger(&JOURNAL).is_ok() {
        log::set_max_level(if cfg!(debug_assertions) {
            LevelFilter::Debug
        } else {
            LevelFilter::Info
        });
    }
}

pub fn listen(sink: impl Fn(LogLine) -> bool + Send + 'static) {
    LINES.listen([], sink);
}

/// A crate we use logs under its own name, and may put anything in.
fn block_of(target: &str) -> Option<&str> {
    let inside = target.strip_prefix(OWN)?.strip_prefix("::")?;
    inside.split("::").next()
}

/// All of a link that may be written down: what follows holds subscription keys.
pub fn link_for_log(link: &str) -> String {
    let Some((scheme, rest)) = link.split_once("://") else {
        return "not a link".to_owned();
    };
    let action = rest.split(['?', '#', '/']).next().unwrap_or_default();
    let plain = |text: &str| {
        text.len() <= 40
            && text
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || b"+.-_".contains(&byte))
    };
    if plain(scheme) && plain(action) {
        format!("{scheme}://{action}")
    } else {
        "a malformed link".to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    #[test]
    fn only_our_own_lines_are_kept_and_each_names_its_block() {
        assert_eq!(block_of("myntra_native::tray::windows"), Some("tray"));
        assert_eq!(block_of("myntra_native"), None);
        assert_eq!(block_of("zbus::connection"), None);
        assert_eq!(block_of("myntra_native_other::x"), None);
    }

    #[test]
    fn a_late_listener_reads_the_last_lines() {
        install();
        for index in 0..WAITING_LINES + 5 {
            log::info!(target: "myntra_native::journal_test", "{index}");
        }
        let heard = Arc::new(Mutex::new(Vec::new()));
        let into = heard.clone();
        listen(move |line| {
            into.lock().unwrap().push(line);
            true
        });
        let heard = heard.lock().unwrap();
        let last = heard
            .iter()
            .rfind(|line| line.block == "journal_test")
            .unwrap();
        assert_eq!(last.text, (WAITING_LINES + 4).to_string());
        assert_eq!(last.level, 2);
        assert!(heard.len() <= WAITING_LINES);
    }

    #[test]
    fn nothing_a_link_carries_is_written_down() {
        let link = "myntra-concord://install-config?url=https%3A%2F%2Fa.example%2Fkey";
        assert_eq!(link_for_log(link), "myntra-concord://install-config");
        assert_eq!(link_for_log("clash://pair/secret"), "clash://pair");
        assert_eq!(link_for_log("clash://pair#secret"), "clash://pair");
        assert_eq!(link_for_log("secret"), "not a link");
        assert_eq!(link_for_log("clash://user:secret@host"), "a malformed link");
        let long = format!("clash://{}", "k".repeat(41));
        assert_eq!(link_for_log(&long), "a malformed link");
    }
}
