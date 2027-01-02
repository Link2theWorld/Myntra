//! A desktop keeps its proxy settings in a place of its own, and the programs on it read
//! that one. KDE has one more, the one of GNOME, for the programs made with GTK.

mod gnome;
mod kde;
mod session;

pub use super::unix::start_this as open_again;
pub use session::{Changes, Ending, ask, is_session_over, language};

use super::layout::Layout;
use super::system::{Place, Settings, System};
use crate::base::{Failure, FailureKind};

const GNOME: &str = "org.gnome.system.proxy";
const MATE: &str = "org.mate.system.proxy";
const KDE: &str = "kde";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Desktop {
    Gnome,
    Mate,
    Kde,
    Other,
}

/// From `XDG_CURRENT_DESKTOP`, where the more particular name comes first.
fn desktop(names: &str) -> Desktop {
    names
        .split(':')
        .find_map(|name| match name.trim().to_ascii_lowercase().as_str() {
            "gnome" | "ubuntu" | "unity" | "budgie" | "x-cinnamon" | "cinnamon" => {
                Some(Desktop::Gnome)
            }
            "mate" => Some(Desktop::Mate),
            "kde" => Some(Desktop::Kde),
            _ => None,
        })
        .unwrap_or(Desktop::Other)
}

#[derive(Default)]
pub struct Here {
    has_written_kde: bool,
}

impl System for Here {
    fn places(&mut self) -> Result<Vec<Place>, Failure> {
        // SAFETY: has no preconditions.
        if unsafe { libc::geteuid() } == 0 {
            // It would be the settings of root, whom nobody browses as.
            return Err(Failure::unsupported("proxy.as-root"));
        }
        let gnome = |id: &str, name: &str, is_unsure: bool| {
            gnome::is_there(id).then(|| Place {
                id: id.to_owned(),
                name: name.to_owned(),
                layout: Layout::Gnome,
                is_unsure,
            })
        };
        let places = match desktop(&std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default()) {
            Desktop::Gnome => Vec::from_iter(gnome(GNOME, "GNOME", false)),
            Desktop::Mate => Vec::from_iter(gnome(MATE, "MATE", false)),
            Desktop::Kde => {
                // Without it only the programs made with GTK would use the proxy.
                kde::tool()?;
                let kde = Place {
                    id: KDE.to_owned(),
                    name: "KDE".to_owned(),
                    layout: Layout::Kde,
                    is_unsure: false,
                };
                [kde]
                    .into_iter()
                    .chain(gnome(GNOME, "GTK", false))
                    .collect()
            }
            Desktop::Other => Vec::from_iter(gnome(GNOME, "GNOME", true)),
        };
        if places.is_empty() {
            return Err(Failure::unsupported("proxy.desktop"));
        }
        Ok(places)
    }

    fn read(&mut self, place: &Place) -> Result<Option<Settings>, Failure> {
        match place.layout {
            Layout::Kde => kde::read().map(Some),
            _ if !gnome::is_there(&place.id) => Ok(None),
            _ => gnome::read(&place.id).map(Some),
        }
    }

    fn write(&mut self, place: &Place, now: &Settings, then: &Settings) -> Result<(), Failure> {
        if place.layout == Layout::Kde {
            self.has_written_kde = true;
            kde::write(now, then)
        } else {
            gnome::write(&place.id, now, then)
        }
    }

    fn finish(&mut self) -> Result<(), Failure> {
        if std::mem::take(&mut self.has_written_kde) {
            kde::tell()?;
        }
        Ok(())
    }
}

/// A system that is managed does not let these be changed.
fn managed() -> Failure {
    Failure::new(FailureKind::ManagedByAdmin, "proxy.managed")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_desktop_is_known_by_any_of_its_names() {
        for (names, expected) in [
            ("GNOME", Desktop::Gnome),
            ("ubuntu:GNOME", Desktop::Gnome),
            ("Budgie:GNOME", Desktop::Gnome),
            ("X-Cinnamon", Desktop::Gnome),
            ("kde", Desktop::Kde),
            ("KDE", Desktop::Kde),
            ("MATE", Desktop::Mate),
            ("XFCE", Desktop::Other),
            ("", Desktop::Other),
        ] {
            assert_eq!(desktop(names), expected, "{names}");
        }
    }
}
