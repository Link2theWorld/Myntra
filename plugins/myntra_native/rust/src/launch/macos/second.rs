//! macOS lets a program run once, but for a copy of it in another place, or when it is
//! told to open a new one. Both would have the same data folder.

use block2::RcBlock;
use objc2::rc::Retained;
use objc2_app_kit::{NSRunningApplication, NSWorkspace, NSWorkspaceOpenConfiguration};
use objc2_foundation::{NSArray, NSBundle, NSError, NSString, NSURL};

/// The Myntra that stays.
pub struct First {
    app: Retained<NSRunningApplication>,
}

/// The one that has run longest, and never the other way round: two that start at the
/// same moment may not both leave.
pub fn running_before_us() -> Option<First> {
    let own = std::process::id().cast_signed();
    let identifier = NSBundle::mainBundle().bundleIdentifier()?;
    let since = started(own)?;
    NSRunningApplication::runningApplicationsWithBundleIdentifier(&identifier)
        .iter()
        .filter_map(|app| {
            let process = app.processIdentifier();
            let started = (started(process)?, process);
            (process != own && started < (since, own) && !app.isTerminated())
                .then_some((started, app))
        })
        .min_by_key(|(started, _)| *started)
        .map(|(_, app)| First { app })
}

/// In microseconds. The date that AppKit has is missing for a program that was not
/// started by the Finder.
fn started(process: i32) -> Option<u64> {
    // SAFETY: every field of the structure may be zero, and the size is its own.
    unsafe {
        let mut facts: libc::proc_bsdinfo = std::mem::zeroed();
        let size = size_of_val(&facts) as i32;
        let read = libc::proc_pidinfo(
            process,
            libc::PROC_PIDTBSDINFO,
            0,
            (&raw mut facts).cast(),
            size,
        );
        (read == size).then(|| facts.pbi_start_tvsec * 1_000_000 + facts.pbi_start_tvusec)
    }
}

impl First {
    /// Gives it the links, or only the word to come up, and ends this program. Where
    /// that fails the lock on the data folder still keeps the two apart.
    pub fn take_over(&self, links: Vec<String>) {
        let Some(place) = self.app.bundleURL() else {
            return log::error!("the Myntra that is running is no app");
        };
        log::info!(
            "Myntra is running already, as process {}",
            self.app.processIdentifier()
        );
        let links: Vec<_> = links
            .iter()
            .filter_map(|link| NSURL::URLWithString(&NSString::from_str(link)))
            .collect();
        let done = RcBlock::new(|_: *mut NSRunningApplication, error: *mut NSError| {
            // SAFETY: null, or an error for as long as this call lasts.
            match unsafe { error.as_ref() } {
                Some(error) => log::error!("the Myntra that is running was not reached: {error}"),
                // SAFETY: the interface has hardly begun and holds nothing yet. What `exit`
                // would clean up is still in use on other threads.
                None => unsafe { libc::_exit(0) },
            }
        });
        let workspace = NSWorkspace::sharedWorkspace();
        let plainly = NSWorkspaceOpenConfiguration::configuration();
        if links.is_empty() {
            workspace.openApplicationAtURL_configuration_completionHandler(
                &place,
                &plainly,
                Some(&done),
            );
        } else {
            workspace.openURLs_withApplicationAtURL_configuration_completionHandler(
                &NSArray::from_retained_slice(&links),
                &place,
                &plainly,
                Some(&done),
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_start_of_a_process_is_known_to_the_microsecond() {
        let own = started(std::process::id().cast_signed()).unwrap();
        assert_eq!(started(std::process::id().cast_signed()), Some(own));
        let mut child = std::process::Command::new("/bin/sleep")
            .arg("30")
            .spawn()
            .unwrap();
        let later = started(child.id().cast_signed());
        child.kill().unwrap();
        child.wait().unwrap();
        assert!(later.unwrap() > own);
        assert_eq!(started(-1), None);
    }

    #[test]
    fn a_program_outside_an_app_is_the_only_one() {
        assert!(running_before_us().is_none());
    }
}
