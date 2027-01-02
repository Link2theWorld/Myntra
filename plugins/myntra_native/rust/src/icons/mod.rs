//! The icons of other programs, as PNG files the interface can show.

mod finder;
mod picture;
mod shelf;
mod system;

#[cfg(any(target_os = "linux", all(unix, test)))]
mod entries;
#[cfg(any(target_os = "linux", all(unix, test)))]
mod flatpak;
#[cfg(any(target_os = "linux", all(unix, test)))]
mod keyfile;
#[cfg(any(target_os = "linux", all(unix, test)))]
mod theme;

#[cfg(target_os = "linux")]
mod built_in;

#[cfg(any(windows, test))]
mod package;
#[cfg(any(target_os = "linux", test))]
mod raster;

#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod platform;
#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(windows)]
#[path = "windows.rs"]
mod platform;

use std::sync::{Arc, OnceLock};
use std::time::Duration;

use crate::api::icons::AppIcon;
use crate::base::{Failure, edition};
use finder::Finder;
use system::{Asked, LARGEST, SMALLEST};

const TIDY_AFTER: Duration = Duration::from_secs(60);

static FINDER: OnceLock<Arc<Finder<platform::Icons>>> = OnceLock::new();

pub async fn find(program: String, pid: Option<u32>, pixels: u32) -> Result<AppIcon, Failure> {
    let finder = match FINDER.get() {
        Some(finder) => finder,
        None => {
            let folder = edition::chosen()?.cache_dir()?.join("app_icons");
            FINDER.get_or_init(|| Finder::new(platform::icons(), folder, TIDY_AFTER))
        }
    };
    let pixels = pixels.clamp(SMALLEST, LARGEST);
    finder
        .find(Asked {
            program,
            pid,
            pixels,
        })
        .await
        .inspect_err(|failure| log::info!("an icon could not be read: {failure}"))
}
