//! The status item in the menu bar. AppKit opens the menu itself, so that the
//! keyboard, VoiceOver and a slide over from the next menu all work.

mod menu;
mod speed;

use std::cell::RefCell;
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use objc2::rc::Retained;
use objc2::{AllocAnyThread, MainThreadMarker};
use objc2_app_kit::{
    NSAccessibility, NSBitmapImageRep, NSImage, NSStatusBar, NSStatusItem,
    NSVariableStatusItemLength,
};
use objc2_foundation::{NSData, NSSize, NSString};

use super::engine::Desk;
use super::rules::{Change, Look};
use super::system::{Hitch, System};
use crate::api::common::Failure;
use crate::base::main_thread::{When, call};
use crate::base::{FailureKind, background};

const SCALES: [&str; 3] = ["2.0x", "3.0x", "4.0x"];
const ICON: f64 = 18.0;

/// The PNG files, the one at scale 1 first.
type Files = Arc<Vec<Vec<u8>>>;

pub struct Real(Arc<Desk>);

struct Item {
    item: Retained<NSStatusItem>,
    /// Without the numbers.
    icon: Option<Retained<NSImage>>,
    /// The menu knows it only weakly.
    _filler: Retained<menu::Filler>,
}

thread_local! {
    static ITEM: RefCell<Option<Item>> = const { RefCell::new(None) };
}

impl Real {
    pub fn new(desk: Arc<Desk>) -> Self {
        Self(desk)
    }
}

impl System for Real {
    type Icon = Files;
    const SHOWS_SPEED: bool = true;

    async fn load(file: &str) -> Result<Files, Failure> {
        let file = PathBuf::from(file);
        background::blocking(move || read(&file)).await
    }

    async fn show(&mut self, look: &Look<Files>, change: Change) -> Result<(), Hitch> {
        let (desk, look) = (self.0.clone(), look.clone());
        call(When::Promptly, move || show(&desk, &look, change))
            .await
            .map_err(Hitch::Later)
    }

    /// It goes with the program. Taken away before, the system would forget where the
    /// user has moved it.
    async fn remove(&mut self) -> bool {
        true
    }
}

fn read(file: &Path) -> Result<Files, Failure> {
    let broken = |detail: &dyn std::fmt::Display| {
        Failure::new(FailureKind::Invalid, "tray.icon")
            .with_detail(format!("{}: {detail}", file.display()))
    };
    let smallest = std::fs::read(file).map_err(|error| broken(&error))?;
    png::Decoder::new(Cursor::new(&smallest))
        .read_info()
        .map_err(|error| broken(&error))?;
    let larger = SCALES.iter().filter_map(|scale| {
        let beside = file.parent()?.join(scale).join(file.file_name()?);
        std::fs::read(beside).ok()
    });
    Ok(Arc::new(std::iter::once(smallest).chain(larger).collect()))
}

fn show(desk: &Arc<Desk>, look: &Look<Files>, change: Change) -> Result<(), Failure> {
    let gone = || Failure::new(FailureKind::Other, "tray.no-button");
    let main = MainThreadMarker::new()
        .ok_or_else(|| Failure::new(FailureKind::Invalid, "tray.main-thread"))?;
    ITEM.with_borrow_mut(|kept| {
        let kept = kept.get_or_insert_with(|| {
            let item =
                NSStatusBar::systemStatusBar().statusItemWithLength(NSVariableStatusItemLength);
            let filler = menu::Filler::new(main, desk.clone());
            item.setMenu(Some(&filler.menu(main)));
            Item {
                item,
                icon: None,
                _filler: filler,
            }
        });
        let button = kept.item.button(main).ok_or_else(gone)?;
        if change.icon {
            kept.icon = Some(image(look)?);
        }
        if let Some(icon) = &kept.icon
            && (change.icon || change.speed)
        {
            button.setImage(Some(&*match &look.speed {
                Some(speed) => speed::beside(icon, speed),
                None => icon.clone(),
            }));
        }
        if change.label {
            button.setAccessibilityLabel(Some(&NSString::from_str(&look.label)));
        }
        Ok(())
    })
}

fn image(look: &Look<Files>) -> Result<Retained<NSImage>, Failure> {
    let size = NSSize::new(ICON, ICON);
    let image = NSImage::initWithSize(NSImage::alloc(), size);
    for file in look.icon.iter() {
        if let Some(picture) = NSBitmapImageRep::imageRepWithData(&NSData::with_bytes(file)) {
            picture.setSize(size);
            image.addRepresentation(&picture);
        }
    }
    if image.representations().is_empty() {
        let failure = Failure::new(FailureKind::Invalid, "tray.icon");
        return Err(failure.with_detail(&look.file));
    }
    image.setTemplate(look.template);
    Ok(image)
}
