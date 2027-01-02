use std::collections::HashMap;
use std::env;
use std::ffi::c_void;
use std::fs;
use std::io;
use std::os::unix::fs::{MetadataExt, symlink};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};

use block2::StackBlock;
use objc2::msg_send;
use objc2::rc::{Retained, autoreleasepool};
use objc2_app_kit::{
    NSAppearance, NSAppearanceNameAqua, NSCompositingOperation, NSGraphicsContext, NSImage,
    NSWorkspace,
};
use objc2_core_foundation::{CGPoint, CGRect, CGSize};
use objc2_core_graphics::{
    CGBitmapContextCreate, CGColorSpace, CGImageAlphaInfo, kCGColorSpaceSRGB,
};
use objc2_foundation::NSString;
use objc2_uniform_type_identifiers::UTTypeApplicationBundle;

use super::picture::Picture;
use super::system::{Asked, Drawn, Source, Subject, state_of, unreadable};
use crate::base::bundle::outermost_app;
use crate::base::files::random_hex;
use crate::base::{Failure, FailureKind, os_version};

/// The list that is new after every update.
const LIST: &str = "Contents/Info.plist";
/// An app from the iPhone has it elsewhere.
const LISTS: [&str; 3] = [LIST, "WrappedBundle/Info.plist", "Info.plist"];
/// The icon that a user gave an app.
const GIVEN: &str = "Icon\r";

#[derive(Default)]
pub struct Icons {
    /// By size. An app without an icon is given this one.
    general: Mutex<HashMap<u32, Arc<Picture>>>,
}

pub fn icons() -> Icons {
    Icons::default()
}

impl Source for Icons {
    /// The app, or the general icon.
    type Origin = Option<PathBuf>;

    fn locate(&self, asked: &Asked) -> Result<Option<Subject<Self::Origin>>, Failure> {
        // A new system draws the same icons in another way.
        let system = os_version::current();
        let (id, state, origin) = if asked.program.is_empty() {
            ("general".to_owned(), String::new(), None)
        } else {
            let Some(app) = outermost_app(Path::new(&asked.program)) else {
                return Ok(None);
            };
            (
                app.to_string_lossy().into_owned(),
                state_of_app(&app)?,
                Some(app),
            )
        };
        Ok(Some(Subject {
            id,
            state: format!("{state} {system:?}"),
            origin,
        }))
    }

    fn draw(&self, origin: &Self::Origin, pixels: u32) -> Result<Option<Drawn>, Failure> {
        autoreleasepool(|_| {
            let general = self.general(pixels)?;
            let Some(app) = origin else {
                return Ok(Some(Drawn::Own(general.png()?)));
            };
            // The icon of a link has an arrow on it, and Safari is a link.
            let app = fs::canonicalize(app).map_err(|error| unreadable(&error))?;
            let stranger = was_updated_in_place(&app).then(|| Stranger::of(&app).ok());
            let shown = stranger.as_ref().and_then(Option::as_ref);
            let path = NSString::from_str(&shown.map_or(&app, |app| &app.0).to_string_lossy());
            let own = drawn(&NSWorkspace::sharedWorkspace().iconForFile(&path), pixels)?;
            Ok(Some(if own.looks_like(&general) {
                Drawn::General
            } else {
                Drawn::Own(own.png()?)
            }))
        })
    }
}

impl Icons {
    fn general(&self, pixels: u32) -> Result<Arc<Picture>, Failure> {
        let mut general = self.general.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(picture) = general.get(&pixels) {
            return Ok(picture.clone());
        }
        let workspace = NSWorkspace::sharedWorkspace();
        // SAFETY: the method takes a type and gives an image, both since macOS 11.
        let icon: Retained<NSImage> =
            unsafe { msg_send![&workspace, iconForContentType: UTTypeApplicationBundle] };
        let picture = Arc::new(drawn(&icon, pixels)?);
        general.insert(pixels, picture.clone());
        Ok(picture)
    }
}

/// An update in place leaves the time of the folder as it was. Some updaters set it when
/// they have finished, and what was read before that may be half of an app.
fn state_of_app(app: &Path) -> Result<String, Failure> {
    let list = LISTS
        .iter()
        .find_map(|list| state_of(&app.join(list)).transpose())
        .transpose()?;
    let states = [list, state_of(app)?, state_of(&app.join(GIVEN))?];
    Ok(states.map(Option::unwrap_or_default).join(" "))
}

/// The system keeps the icon of an app until the time of its folder changes, and after
/// such an update it goes on giving the old one. Not for an app from the iPhone, which
/// the App Store replaces as a whole.
fn was_updated_in_place(app: &Path) -> bool {
    let changed = |path: &Path| {
        let data = fs::metadata(path).ok()?;
        Some((data.ctime(), data.ctime_nsec()))
    };
    changed(&app.join(LIST)) > changed(app) && !app.join(GIVEN).exists()
}

/// An app that the system has never seen, and has to look at: a folder with links to
/// all that is in the real one.
struct Stranger(PathBuf);

impl Stranger {
    fn of(app: &Path) -> io::Result<Self> {
        let folder = env::temp_dir().join(format!("{}.app", random_hex::<16>()?));
        fs::create_dir(&folder)?;
        let stranger = Self(folder);
        for part in fs::read_dir(app)? {
            let part = part?;
            symlink(part.path(), stranger.0.join(part.file_name()))?;
        }
        Ok(stranger)
    }
}

impl Drop for Stranger {
    /// Link by link, because nothing here may ever follow one.
    fn drop(&mut self) {
        for link in fs::read_dir(&self.0).into_iter().flatten().flatten() {
            let _ = fs::remove_file(link.path());
        }
        let _ = fs::remove_dir(&self.0);
    }
}

fn drawn(icon: &NSImage, pixels: u32) -> Result<Picture, Failure> {
    let broken = || Failure::new(FailureKind::Other, "icons.not-drawn");
    let side = pixels as usize;
    let mut rgba = vec![0; side * side * 4];
    // SAFETY: a constant of the system.
    let space = CGColorSpace::with_name(Some(unsafe { kCGColorSpaceSRGB })).ok_or_else(broken)?;
    // SAFETY: the memory has as many rows of as many bytes, and outlives the context.
    let context = unsafe {
        CGBitmapContextCreate(
            rgba.as_mut_ptr().cast::<c_void>(),
            side,
            side,
            8,
            side * 4,
            Some(&space),
            CGImageAlphaInfo::PremultipliedLast.0,
        )
    }
    .ok_or_else(broken)?;
    let place = CGRect::new(
        CGPoint::ZERO,
        CGSize::new(f64::from(pixels), f64::from(pixels)),
    );
    let canvas = NSGraphicsContext::graphicsContextWithCGContext_flipped(&context, false);
    let draw = StackBlock::new(|| {
        NSGraphicsContext::saveGraphicsState_class();
        NSGraphicsContext::setCurrentContext(Some(&canvas));
        icon.drawInRect_fromRect_operation_fraction(
            place,
            CGRect::ZERO,
            NSCompositingOperation::Copy,
            1.0,
        );
        NSGraphicsContext::restoreGraphicsState_class();
    });
    // The system draws icons for the dark a little differently, and these are kept for
    // both. SAFETY: a constant of the system.
    let light = NSAppearance::appearanceNamed(unsafe { NSAppearanceNameAqua });
    light
        .ok_or_else(broken)?
        .performAsCurrentDrawingAppearance(&draw);
    drop((canvas, context));
    Ok(Picture::from_premultiplied(pixels, rgba))
}

#[cfg(test)]
mod tests {
    use super::super::picture::read_png;
    use super::*;
    use objc2::AllocAnyThread;
    use std::time::SystemTime;

    const FINDER: &str = "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder";

    fn asked(program: &str) -> Asked {
        Asked {
            program: program.to_owned(),
            pid: None,
            pixels: 52,
        }
    }

    fn state(program: &Path) -> String {
        let asked = asked(&program.to_string_lossy());
        Icons::default().locate(&asked).unwrap().unwrap().state
    }

    fn read(png: &[u8]) -> Picture {
        let (side, _, rgba) = read_png(png).unwrap();
        Picture { side, rgba }
    }

    #[test]
    fn colours_come_out_as_they_went_in() {
        let rgba = (0..52 * 52)
            .flat_map(|at: u32| [(at * 7) as u8, (at * 31) as u8, (at * 101) as u8, 255])
            .collect();
        let picture = Picture { side: 52, rgba };
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("colours.png");
        fs::write(&file, picture.png().unwrap()).unwrap();
        let file = NSString::from_str(&file.to_string_lossy());
        let icon = NSImage::initWithContentsOfFile(NSImage::alloc(), &file).unwrap();
        assert!(drawn(&icon, 52).unwrap() == picture);
    }

    #[test]
    fn an_app_has_its_own_icon_and_a_command_has_none() {
        let icons = Icons::default();
        let finder = icons.locate(&asked(FINDER)).unwrap().unwrap();
        assert_eq!(finder.id, "/System/Library/CoreServices/Finder.app");
        let Some(Drawn::Own(png)) = icons.draw(&finder.origin, 52).unwrap() else {
            panic!("the Finder has an icon");
        };
        assert_eq!(super::super::picture::png_size(&png), Some((52, 52)));
        for command in [
            "/usr/bin/true",
            "/missing.app/Contents/MacOS/a",
            "a.app",
            " ",
        ] {
            assert!(icons.locate(&asked(command)).unwrap().is_none());
        }
    }

    #[test]
    fn a_link_to_an_app_has_the_icon_of_the_app() {
        let dir = tempfile::tempdir().unwrap();
        let link = dir.path().join("Link.app");
        let finder = PathBuf::from("/System/Library/CoreServices/Finder.app");
        std::os::unix::fs::symlink(&finder, &link).unwrap();
        let [own, linked] =
            [finder, link].map(|app| match Icons::default().draw(&Some(app), 52).unwrap() {
                Some(Drawn::Own(png)) => read(&png),
                _ => panic!("the Finder has an icon"),
            });
        assert!(own.looks_like(&linked));
    }

    /// The system puts a sign on top for an app that cannot run.
    fn put_app(app: &Path, version: u32) {
        let parts = app.join("Contents");
        fs::create_dir_all(parts.join("MacOS")).unwrap();
        fs::create_dir_all(parts.join("Resources")).unwrap();
        fs::copy("/usr/bin/true", parts.join("MacOS/plain")).unwrap();
        let list = format!(
            "<plist version=\"1.0\"><dict>\
             <key>CFBundleExecutable</key><string>plain</string>\
             <key>CFBundleIconFile</key><string>plain</string>\
             <key>CFBundleIdentifier</key><string>example.plain</string>\
             <key>CFBundleVersion</key><string>{version}</string>\
             <key>CFBundlePackageType</key><string>APPL</string></dict></plist>"
        );
        fs::write(parts.join("Info.plist"), list).unwrap();
    }

    /// The simplest file of the kind: one picture, 128 pixels wide.
    fn put_icon(app: &Path, colour: [u8; 4]) {
        let rgba = colour.repeat(128 * 128);
        let png = Picture { side: 128, rgba }.png().unwrap();
        let length = |more: usize| ((png.len() + more) as u32).to_be_bytes();
        let file = [b"icns", &length(16)[..], b"ic07", &length(8)[..], &png].concat();
        fs::write(app.join("Contents/Resources/plain.icns"), file).unwrap();
    }

    /// The system lets a little light fall on every icon.
    fn is_red(app: &Path) -> bool {
        let Some(Drawn::Own(png)) = Icons::default().draw(&Some(app.to_owned()), 52).unwrap()
        else {
            panic!("it has an icon");
        };
        let [red, _, blue, _] = read(&png).rgba.as_chunks().0[26 * 52 + 26];
        red > blue
    }

    #[test]
    fn an_app_without_an_icon_is_given_the_general_one() {
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Plain.app");
        put_app(&app, 1);
        let drawn = Icons::default().draw(&Some(app), 52).unwrap();
        assert!(matches!(drawn, Some(Drawn::General)));
    }

    #[test]
    fn an_app_updated_in_place_has_its_new_icon() {
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Plain.app");
        put_app(&app, 1);
        put_icon(&app, [230, 30, 30, 255]);
        fs::File::open(&app)
            .and_then(|folder| folder.set_modified(SystemTime::now()))
            .unwrap();
        assert!(!was_updated_in_place(&app));
        assert!(is_red(&app));
        let before = state(&app);
        put_icon(&app, [30, 30, 230, 255]);
        put_app(&app, 2);
        assert_ne!(state(&app), before);
        assert!(was_updated_in_place(&app));
        assert!(!is_red(&app));
        let stranger = Stranger::of(&app).unwrap();
        let folder = stranger.0.clone();
        assert!(folder.join("Contents/Info.plist").is_file());
        drop(stranger);
        assert!(!folder.exists() && app.join("Contents/Info.plist").is_file());
    }

    #[test]
    fn what_an_updater_does_at_the_end_shows() {
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Plain.app");
        put_app(&app, 1);
        let before = state(&app);
        fs::File::open(&app)
            .and_then(|folder| folder.set_modified(SystemTime::UNIX_EPOCH))
            .unwrap();
        assert_ne!(state(&app), before);
    }

    #[test]
    fn an_update_shows_wherever_an_app_has_its_list() {
        for list in LISTS {
            let dir = tempfile::tempdir().unwrap();
            let app = dir.path().join("Some.app");
            let list = app.join(list);
            fs::create_dir_all(list.parent().unwrap()).unwrap();
            fs::write(&list, "1").unwrap();
            let before = state(&app);
            assert_eq!(state(&app), before);
            fs::write(&list, "1.1").unwrap();
            assert_ne!(state(&app), before, "{}", list.display());
        }
    }

    #[test]
    fn an_icon_given_by_the_user_shows() {
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Some.app");
        fs::create_dir_all(app.join("Contents")).unwrap();
        fs::write(app.join("Contents/Info.plist"), "1").unwrap();
        let before = state(&app);
        fs::write(app.join(GIVEN), "").unwrap();
        assert_ne!(state(&app), before);
    }
}

/// `ICONS=<folder> cargo test --release icons_of_this_mac -- --ignored --nocapture`
/// reads every app, leaves the pictures in the folder, and says how long it took.
#[cfg(test)]
mod speed {
    use super::super::finder::Finder;
    use super::*;
    use crate::base::background;
    use std::time::{Duration, Instant};

    fn apps() -> Vec<String> {
        [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
        ]
        .iter()
        .flat_map(|folder| std::fs::read_dir(folder).into_iter().flatten().flatten())
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|extension| extension == "app"))
        .map(|path| path.to_string_lossy().into_owned())
        .collect()
    }

    fn report(what: &str, mut took: Vec<Duration>) {
        took.sort();
        println!(
            "{what}: {} icons, {:?} in all, {:?} in the middle, {:?} for 95%, {:?} at most",
            took.len(),
            took.iter().sum::<Duration>(),
            took[took.len() / 2],
            took[took.len() * 95 / 100],
            took[took.len() - 1],
        );
    }

    #[test]
    #[ignore = "a measurement"]
    fn icons_of_this_mac() {
        let folder = PathBuf::from(std::env::var_os("ICONS").unwrap());
        let _ = std::fs::remove_dir_all(&folder);
        let apps = apps();
        let hour = Duration::from_secs(3600);
        for pixels in [52, 104] {
            let finder = Finder::new(Icons::default(), folder.clone(), hour);
            let ask = |app: &String| {
                let started = Instant::now();
                let asked = Asked {
                    program: app.clone(),
                    pid: None,
                    pixels,
                };
                background::block_on(finder.find(asked)).unwrap();
                started.elapsed()
            };
            report(&format!("{pixels} new"), apps.iter().map(ask).collect());
            report(&format!("{pixels} known"), apps.iter().map(ask).collect());
        }
        let _ = std::fs::remove_dir_all(&folder);
        let finder = Finder::new(Icons::default(), folder, hour);
        let started = Instant::now();
        background::block_on(async {
            let asked: Vec<_> = apps
                .iter()
                .map(|app| {
                    let finder = finder.clone();
                    let asked = Asked {
                        program: app.clone(),
                        pid: None,
                        pixels: 104,
                    };
                    background::spawn(async move { finder.find(asked).await })
                })
                .collect();
            for asked in asked {
                asked.await.unwrap().unwrap();
            }
        });
        println!("all at once: {:?}", started.elapsed());
    }
}
