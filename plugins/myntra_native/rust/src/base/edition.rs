//! Myntra goes out in two editions that can be installed side by side, and every
//! name one of them leaves on a computer is in this table.

use std::path::PathBuf;
use std::sync::OnceLock;

use super::{Failure, FailureKind};
use crate::api::common::Identity;

#[derive(Debug, PartialEq, Eq)]
pub struct Edition {
    /// What the runner and the interface call it.
    pub name: &'static str,
    /// The window title, and the name of the autostart entry.
    pub display_name: &'static str,
    pub mac_bundle: &'static str,
    /// The D-Bus name and the window group too, so a running older version hears us.
    pub linux_app: &'static str,
    /// KDE keeps the user's "always shown" under this, whatever the program is called.
    pub linux_tray: &'static str,
    pub schemes: &'static [&'static str],
    /// The hidden desktop file that claims the schemes outside a system package.
    pub linux_link_file: &'static str,
    /// Below `%APPDATA%`.
    windows_data: &'static str,
    keeps_cache_with_data: bool,
    pub windows_helper: &'static str,
    /// Empty where the edition has no helper.
    pub mac_helper: &'static str,
    pub linux_helper: &'static str,
    pub windows_core_pipe: &'static str,
}

pub static CONCORD: Edition = Edition {
    name: "concord",
    display_name: "Myntra Concord",
    mac_bundle: "io.github.link2theworld.myntra.concord",
    linux_app: "io.github.link2theworld.myntra.concord",
    linux_tray: "myntra-concord",
    schemes: &["myntra-concord"],
    linux_link_file: "myntra-concord-url-handler.desktop",
    windows_data: r"io.github.link2theworld.myntra.concord",
    keeps_cache_with_data: true,
    windows_helper: "MyntraConcordHelper",
    mac_helper: "/var/run/myntra-concord-helper.sock",
    linux_helper: "/run/myntra-concord/helper.sock",
    windows_core_pipe: "MyntraConcord_",
};

pub static STANDARD: Edition = Edition {
    name: "standard",
    display_name: "Myntra",
    mac_bundle: "io.github.link2theworld.myntra",
    linux_app: "com.follow.clash",
    linux_tray: "FlClash",
    schemes: &["clash", "clashmeta", "myntra"],
    linux_link_file: "flclash-url-handler.desktop",
    windows_data: r"Link2theWorld\Myntra",
    keeps_cache_with_data: false,
    windows_helper: "MyntraHelperService",
    mac_helper: "",
    linux_helper: "/run/flclash/helper.sock",
    windows_core_pipe: "MyntraCore_",
};

/// The test bench. It shares no name with an edition, so a run on a computer that
/// has Myntra leaves that one alone.
pub static STAGE: Edition = Edition {
    name: "stage",
    display_name: "Myntra Stage",
    mac_bundle: "io.github.link2theworld.myntra.stage",
    linux_app: "io.github.link2theworld.myntra.stage",
    linux_tray: "myntra-stage",
    schemes: &["myntra-stage"],
    linux_link_file: "myntra-stage-url-handler.desktop",
    windows_data: r"io.github.link2theworld.myntra.stage",
    keeps_cache_with_data: true,
    windows_helper: "MyntraStageHelper",
    mac_helper: "/var/run/myntra-stage-helper.sock",
    linux_helper: "/run/myntra-stage/helper.sock",
    windows_core_pipe: "MyntraStage_",
};

static CHOSEN: OnceLock<&'static Edition> = OnceLock::new();

/// The runner asks first and the interface again; they have to agree.
pub fn choose(name: &str) -> Result<&'static Edition, Failure> {
    let edition = [&CONCORD, &STANDARD, &STAGE]
        .into_iter()
        .find(|edition| edition.name == name)
        .ok_or_else(|| {
            Failure::new(FailureKind::Invalid, "start.unknown-edition").with_detail(name)
        })?;
    let chosen = *CHOSEN.get_or_init(|| edition);
    if chosen == edition {
        Ok(chosen)
    } else {
        Err(
            Failure::new(FailureKind::Invalid, "start.edition-mismatch").with_detail(format!(
                "the program is {}, the interface {name}",
                chosen.name
            )),
        )
    }
}

pub fn chosen() -> Result<&'static Edition, Failure> {
    CHOSEN
        .get()
        .copied()
        .ok_or_else(|| Failure::new(FailureKind::NotReady, "start.not-started"))
}

impl Edition {
    pub fn identity(&self) -> Result<Identity, Failure> {
        Ok(Identity {
            display_name: self.display_name.to_owned(),
            app_id: self.app_id(),
            schemes: self
                .schemes
                .iter()
                .map(|&scheme| scheme.to_owned())
                .collect(),
            data_dir: self.data_dir()?.to_string_lossy().into_owned(),
            cache_dir: self.cache_dir()?.to_string_lossy().into_owned(),
        })
    }

    #[cfg(target_os = "macos")]
    pub fn app_id(&self) -> String {
        bundle_identifier().unwrap_or_else(|| self.mac_bundle.to_owned())
    }

    #[cfg(target_os = "linux")]
    pub fn app_id(&self) -> String {
        program_name()
            .filter(|name| name.strip_suffix(".dev") == Some(self.linux_app))
            .unwrap_or_else(|| self.linux_app.to_owned())
    }

    #[cfg(windows)]
    pub fn app_id(&self) -> String {
        self.mac_bundle.to_owned()
    }

    #[cfg(target_os = "macos")]
    pub fn data_dir(&self) -> Result<PathBuf, Failure> {
        Ok(home()?
            .join("Library/Application Support")
            .join(self.app_id()))
    }

    #[cfg(target_os = "linux")]
    pub fn data_dir(&self) -> Result<PathBuf, Failure> {
        Ok(xdg_dir("XDG_DATA_HOME", ".local/share")?.join(self.app_id()))
    }

    #[cfg(windows)]
    pub fn data_dir(&self) -> Result<PathBuf, Failure> {
        use windows_sys::Win32::UI::Shell::FOLDERID_RoamingAppData;
        Ok(super::win::known_folder(&FOLDERID_RoamingAppData)?.join(self.windows_data))
    }

    pub fn cache_dir(&self) -> Result<PathBuf, Failure> {
        if self.keeps_cache_with_data {
            return Ok(self.data_dir()?.join("cache"));
        }
        #[cfg(target_os = "macos")]
        return Ok(home()?.join("Library/Caches").join(self.app_id()));
        #[cfg(target_os = "linux")]
        return Ok(xdg_dir("XDG_CACHE_HOME", ".cache")?.join(self.app_id()));
        #[cfg(windows)]
        {
            use windows_sys::Win32::UI::Shell::FOLDERID_LocalAppData;
            Ok(super::win::known_folder(&FOLDERID_LocalAppData)?.join(self.windows_data))
        }
    }
}

#[cfg(unix)]
pub fn home() -> Result<PathBuf, Failure> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|home| home.is_absolute())
        .ok_or_else(|| Failure::new(FailureKind::Other, "start.no-home"))
}

/// A relative value is to be ignored, says the base directory specification.
#[cfg(target_os = "linux")]
pub fn xdg_dir(variable: &str, below_home: &str) -> Result<PathBuf, Failure> {
    match std::env::var_os(variable).map(PathBuf::from) {
        Some(dir) if dir.is_absolute() => Ok(dir),
        _ => Ok(home()?.join(below_home)),
    }
}

/// A debug build has a bundle identifier of its own, and its own data with it.
/// A test runs inside a program that is not Myntra at all.
#[cfg(target_os = "macos")]
fn bundle_identifier() -> Option<String> {
    let identifier = objc2_foundation::NSBundle::mainBundle()
        .bundleIdentifier()?
        .to_string();
    identifier
        .starts_with("io.github.link2theworld.myntra")
        .then_some(identifier)
}

/// The Linux runner sets its program name to the application id, which in a debug
/// build ends in `.dev`.
#[cfg(target_os = "linux")]
fn program_name() -> Option<String> {
    // SAFETY: returns null or a nul-terminated string that GLib never frees.
    let name = unsafe { glib_sys::g_get_prgname() };
    if name.is_null() {
        return None;
    }
    // SAFETY: not null, and nul-terminated as said above.
    let name = unsafe { std::ffi::CStr::from_ptr(name) };
    name.to_str().ok().map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    #[test]
    fn no_two_editions_share_a_name_on_the_computer() {
        let mut owners = HashMap::new();
        for edition in [&CONCORD, &STANDARD, &STAGE] {
            let names = [
                edition.name,
                edition.display_name,
                edition.mac_bundle,
                edition.linux_tray,
                edition.linux_link_file,
                edition.windows_helper,
                edition.linux_helper,
                edition.windows_core_pipe,
            ];
            for name in names.iter().chain(edition.schemes) {
                let owner = *owners.entry(*name).or_insert(edition.name);
                assert_eq!(owner, edition.name, "both leave {name} behind");
            }
        }
    }

    #[test]
    fn an_unknown_edition_and_a_second_one_are_refused() {
        assert_eq!(choose("other").unwrap_err().code, "start.unknown-edition");
        assert_eq!(choose("stage").unwrap(), &STAGE);
        assert_eq!(choose("stage").unwrap(), &STAGE);
        assert_eq!(
            choose("concord").unwrap_err().code,
            "start.edition-mismatch"
        );
        assert_eq!(chosen().unwrap(), &STAGE);
    }

    #[test]
    fn the_data_of_an_edition_is_in_a_folder_of_its_own() {
        let concord = CONCORD.identity().unwrap();
        let stage = STAGE.identity().unwrap();
        assert!(concord.data_dir.ends_with("myntra.concord"));
        assert!(stage.data_dir.ends_with("myntra.stage"));
        assert!(PathBuf::from(&concord.cache_dir).starts_with(&concord.data_dir));
    }
}
