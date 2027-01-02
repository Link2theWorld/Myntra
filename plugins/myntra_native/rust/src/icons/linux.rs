use std::collections::HashMap;
use std::env;
use std::ffi::{CStr, CString, OsStr};
use std::fs;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};
use std::slice;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use gdk_pixbuf_sys::{
    GDK_COLORSPACE_RGB, GdkPixbuf, gdk_pixbuf_get_bits_per_sample, gdk_pixbuf_get_colorspace,
    gdk_pixbuf_get_height, gdk_pixbuf_get_n_channels, gdk_pixbuf_get_rowstride,
    gdk_pixbuf_get_width, gdk_pixbuf_new_from_file_at_scale, gdk_pixbuf_read_pixels,
};
use gio_sys::{
    g_settings_get_string, g_settings_new_full, g_settings_schema_has_key,
    g_settings_schema_source_get_default, g_settings_schema_source_lookup, g_settings_schema_unref,
};
use glib_sys::{GError, GTRUE, g_error_free, g_free};
use gobject_sys::g_object_unref;

use super::built_in;
use super::entries::Catalog;
use super::flatpak::{Flatpaks, without_mark};
use super::keyfile::value;
use super::picture::{png_size, read_png};
use super::raster::fitted;
use super::system::{Asked, Drawn, LARGEST, Source, Subject, state_of, unreadable};
use super::theme::Themes;
use crate::base::edition::{home, xdg_dir};
use crate::base::{Failure, FailureKind};

/// A program that was installed meanwhile is known after this long.
const FRESH_FOR: Duration = Duration::from_secs(30);

const GENERAL: &str = "application-x-executable";
/// Themes that have it, for a theme of the user that has not.
const SPARE_THEMES: [&str; 3] = ["Adwaita", "breeze", "gnome"];

pub struct Icons {
    read: Box<dyn Fn() -> Result<Desktop, Failure> + Send + Sync>,
    desktop: Mutex<Option<Arc<Desktop>>>,
}

pub fn icons() -> Icons {
    Icons {
        read: Box::new(|| Ok(Desktop::read(&Places::of_this_user()?, icon_theme()))),
        desktop: Mutex::default(),
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Origin {
    File(PathBuf),
    /// Among the icons that GTK has in itself.
    BuiltIn(CString),
    /// The entry of the program asks for that one.
    General,
}

impl Source for Icons {
    type Origin = Origin;

    fn locate(&self, asked: &Asked) -> Result<Option<Subject<Self::Origin>>, Failure> {
        let desktop = self.desktop()?;
        let (id, entry, icon) = if asked.program.is_empty() {
            ("general".to_owned(), String::new(), GENERAL)
        } else {
            let program = without_mark(&asked.program);
            let flatpak = desktop.flatpaks.app_of(program, asked.pid);
            let Some(entry) = desktop.catalog.find(program, flatpak.as_deref()) else {
                return Ok(None);
            };
            (
                entry.file.to_string_lossy().into_owned(),
                state_of(&entry.file)?.unwrap_or_default(),
                entry.icon.as_str(),
            )
        };
        let Some((origin, state)) = desktop.icon(icon, asked.pixels)? else {
            return Ok(None);
        };
        let is_general = icon == GENERAL && !asked.program.is_empty();
        Ok(Some(Subject {
            id,
            state: format!("{} {entry} {origin:?} {state}", desktop.theme),
            origin: if is_general { Origin::General } else { origin },
        }))
    }

    fn draw(&self, origin: &Self::Origin, pixels: u32) -> Result<Option<Drawn>, Failure> {
        let png = match origin {
            Origin::File(file) => read(file, pixels)?,
            Origin::BuiltIn(path) => match built_in::read(path) {
                Some(png) => png,
                None => return Ok(None),
            },
            Origin::General => return Ok(Some(Drawn::General)),
        };
        Ok(Some(Drawn::Own(png)))
    }
}

impl Icons {
    /// Reading it takes some milliseconds, and the others wait for whoever does.
    fn desktop(&self) -> Result<Arc<Desktop>, Failure> {
        let mut kept = self.desktop.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(desktop) = kept.as_ref().filter(|desktop| desktop.is_fresh()) {
            return Ok(desktop.clone());
        }
        let desktop = Arc::new((self.read)()?);
        *kept = Some(desktop.clone());
        Ok(desktop)
    }
}

/// Where this user has what.
struct Places {
    /// Folders with `applications`, `icons` and `pixmaps` in them, the first before the
    /// others.
    data: Vec<PathBuf>,
    home: PathBuf,
    search: Vec<PathBuf>,
    processes: PathBuf,
}

impl Places {
    fn of_this_user() -> Result<Self, Failure> {
        let own = xdg_dir("XDG_DATA_HOME", ".local/share")?;
        let shared = env::var_os("XDG_DATA_DIRS").filter(|dirs| !dirs.is_empty());
        let mut data = vec![own.clone(), own.join("flatpak/exports/share")];
        data.extend(env::split_paths(
            shared
                .as_deref()
                .unwrap_or(OsStr::new("/usr/local/share:/usr/share")),
        ));
        // Flatpak and Snap put theirs into the variable, but not for every session.
        data.extend(
            [
                "/usr/share",
                "/var/lib/flatpak/exports/share",
                "/var/lib/snapd/desktop",
            ]
            .map(PathBuf::from),
        );
        let search = env::var_os("PATH").unwrap_or_default();
        let mut search: Vec<_> = env::split_paths(&search).collect();
        search.extend(["/usr/local/bin", "/usr/bin", "/usr/games"].map(PathBuf::from));
        Ok(Self {
            data: once_each(data),
            home: home()?,
            search: once_each(search),
            processes: PathBuf::from("/proc"),
        })
    }
}

fn once_each(paths: Vec<PathBuf>) -> Vec<PathBuf> {
    let mut each: Vec<PathBuf> = Vec::new();
    for path in paths {
        if path.is_absolute() && !each.contains(&path) {
            each.push(path);
        }
    }
    each
}

/// The programs and the theme, as they were a moment ago.
struct Desktop {
    read_at: Instant,
    theme: String,
    catalog: Catalog,
    themes: Themes,
    flatpaks: Flatpaks,
    /// By name and size, because a theme has the file in any of a hundred folders.
    places: Mutex<HashMap<(String, u32), Option<Origin>>>,
}

impl Desktop {
    fn read(places: &Places, theme: String) -> Self {
        let below =
            |name: &str| -> Vec<_> { places.data.iter().map(|dir| dir.join(name)).collect() };
        let mut bases = vec![places.home.join(".icons")];
        bases.extend(below("icons"));
        Self {
            read_at: Instant::now(),
            catalog: Catalog::read(
                &below("applications"),
                &places.search,
                &["/opt", "/usr"].map(PathBuf::from),
            ),
            themes: Themes::read(&theme, &SPARE_THEMES, &bases, &below("pixmaps")),
            flatpaks: Flatpaks::new(places.processes.clone()),
            places: Mutex::default(),
            theme,
        }
    }

    /// Where it is, and the state of the file.
    fn icon(&self, name: &str, pixels: u32) -> Result<Option<(Origin, String)>, Failure> {
        let mut places = self.places.lock().unwrap_or_else(PoisonError::into_inner);
        let asked = (name.to_owned(), pixels);
        let place = places.entry(asked.clone()).or_insert_with(|| {
            let file = self.themes.find(name, pixels).map(Origin::File);
            file.or_else(|| built_in::find(name, pixels).map(Origin::BuiltIn))
        });
        let Some(place) = place.clone() else {
            return Ok(None);
        };
        let state = match &place {
            Origin::File(file) => state_of(file)?,
            _ => Some(String::new()),
        };
        if state.is_none() {
            places.remove(&asked);
        }
        Ok(state.map(|state| (place, state)))
    }

    fn is_fresh(&self) -> bool {
        self.read_at.elapsed() < FRESH_FOR
    }
}

/// Asked of the desktop and not of GTK, which answers on the main thread only.
fn icon_theme() -> String {
    let desktops = env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
    let is_on = |name: &str| {
        desktops
            .split(':')
            .any(|desktop| desktop.eq_ignore_ascii_case(name))
    };
    if is_on("KDE") {
        return kde_theme().unwrap_or_else(|| "breeze".to_owned());
    }
    let schema = if is_on("X-Cinnamon") {
        c"org.cinnamon.desktop.interface"
    } else if is_on("MATE") {
        c"org.mate.interface"
    } else {
        c"org.gnome.desktop.interface"
    };
    setting(schema, c"icon-theme").unwrap_or_else(|| "Adwaita".to_owned())
}

fn kde_theme() -> Option<String> {
    let own = xdg_dir("XDG_CONFIG_HOME", ".config").ok()?;
    [
        own.clone(),
        own.join("kdedefaults"),
        PathBuf::from("/etc/xdg"),
    ]
    .iter()
    .filter_map(|folder| fs::read_to_string(folder.join("kdeglobals")).ok())
    .find_map(|globals| value(&globals, "Icons", "Theme").map(str::to_owned))
}

/// None where the schema or the key is not installed, which GIO itself would end the
/// program for.
fn setting(schema: &CStr, key: &CStr) -> Option<String> {
    // SAFETY: GIO reads settings on any thread. Every object is checked before it is
    // used and let go of once, and the strings outlive the calls.
    unsafe {
        let source = g_settings_schema_source_get_default();
        if source.is_null() {
            return None;
        }
        let schema = g_settings_schema_source_lookup(source, schema.as_ptr(), GTRUE);
        if schema.is_null() {
            return None;
        }
        let mut value = null_mut();
        if g_settings_schema_has_key(schema, key.as_ptr()) != 0 {
            let settings = g_settings_new_full(schema, null_mut(), null());
            value = g_settings_get_string(settings, key.as_ptr());
            g_object_unref(settings.cast());
        }
        g_settings_schema_unref(schema);
        if value.is_null() {
            return None;
        }
        let text = CStr::from_ptr(value).to_string_lossy().into_owned();
        g_free(value.cast());
        Some(text).filter(|text| !text.is_empty())
    }
}

/// A PNG file that is square and not too large is taken as it is.
fn read(file: &Path, pixels: u32) -> Result<Vec<u8>, Failure> {
    let content = fs::read(file).map_err(|error| unreadable(&error))?;
    let (width, height, rgba) = match png_size(&content) {
        Some((width, height)) if width == height && width <= LARGEST => return Ok(content),
        Some(_) => read_png(&content)?,
        None => Pixbuf::read(file, pixels)?.rgba(),
    };
    fitted(width, height, &rgba, pixels).png()
}

/// Everything else is for the library of the system, on whatever thread this is.
struct Pixbuf(*mut GdkPixbuf);

impl Pixbuf {
    fn read(file: &Path, pixels: u32) -> Result<Self, Failure> {
        let broken = Failure::new(FailureKind::Other, "icons.broken");
        let name = CString::new(file.as_os_str().as_bytes()).map_err(|_| broken.clone())?;
        let side = pixels as i32;
        let mut error: *mut GError = null_mut();
        // SAFETY: the name and the place for the error outlive the call.
        let pixbuf = unsafe {
            gdk_pixbuf_new_from_file_at_scale(name.as_ptr(), side, side, GTRUE, &mut error)
        };
        if !pixbuf.is_null() {
            return Ok(Self(pixbuf));
        }
        if error.is_null() {
            return Err(broken);
        }
        // SAFETY: a call that fails leaves an error, which is ours to free.
        let code = unsafe {
            let code = (*error).code;
            g_error_free(error);
            code
        };
        // Its text has the path in it, and a log is something people show to others.
        Err(broken.with_os_code(code))
    }

    fn rgba(&self) -> (u32, u32, Vec<u8>) {
        // SAFETY: a pixbuf that was made has all of these, and keeps them.
        let (width, height, channels, row, pixels) = unsafe {
            debug_assert_eq!(gdk_pixbuf_get_bits_per_sample(self.0), 8);
            debug_assert_eq!(gdk_pixbuf_get_colorspace(self.0), GDK_COLORSPACE_RGB);
            (
                gdk_pixbuf_get_width(self.0) as usize,
                gdk_pixbuf_get_height(self.0) as usize,
                gdk_pixbuf_get_n_channels(self.0) as usize,
                gdk_pixbuf_get_rowstride(self.0) as usize,
                gdk_pixbuf_read_pixels(self.0),
            )
        };
        let mut rgba = Vec::with_capacity(width * height * 4);
        for line in 0..height {
            // SAFETY: the last row may end with its last pixel, and no row is read further.
            let line = unsafe { slice::from_raw_parts(pixels.add(line * row), width * channels) };
            for pixel in line.chunks_exact(channels) {
                let alpha = pixel.get(3).copied().unwrap_or(255);
                rgba.extend([pixel[0], pixel[1], pixel[2], alpha]);
            }
        }
        (width as u32, height as u32, rgba)
    }
}

impl Drop for Pixbuf {
    fn drop(&mut self) {
        // SAFETY: ours alone, and not used after this.
        unsafe { g_object_unref(self.0.cast()) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::icons::picture::Picture;
    use std::os::unix::fs::symlink;
    use std::sync::atomic::{AtomicU32, Ordering};

    struct Rig {
        dir: tempfile::TempDir,
    }

    impl Rig {
        fn new() -> Self {
            let rig = Self {
                dir: tempfile::tempdir().unwrap(),
            };
            for theme in ["hicolor", "Mine", "Other"] {
                let index = "[Icon Theme]\nDirectories=apps\n[apps]\nSize=52\nType=Fixed\n";
                rig.put(
                    &format!("share/icons/{theme}/index.theme"),
                    index.as_bytes(),
                );
            }
            rig.put(
                "share/applications/player.desktop",
                b"[Desktop Entry]\nType=Application\nExec=player\nIcon=player\n",
            );
            rig.put("bin/player", b"");
            rig
        }

        fn path(&self, file: &str) -> PathBuf {
            self.dir.path().canonicalize().unwrap().join(file)
        }

        fn put(&self, file: &str, content: &[u8]) {
            let path = self.path(file);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, content).unwrap();
        }

        fn places(&self) -> Places {
            Places {
                data: vec![self.path("share")],
                home: self.path("home"),
                search: vec![self.path("bin")],
                processes: self.path("proc"),
            }
        }

        fn icons(&self, theme: &'static str) -> Icons {
            let places = self.places();
            Icons {
                read: Box::new(move || Ok(Desktop::read(&places, theme.to_owned()))),
                desktop: Mutex::default(),
            }
        }

        fn locate(&self, icons: &Icons, program: &str) -> Option<Subject<Origin>> {
            let program = if program.is_empty() {
                String::new()
            } else {
                self.path(program).to_string_lossy().into_owned()
            };
            icons.locate(&asked(&program)).unwrap()
        }
    }

    fn asked(program: &str) -> Asked {
        Asked {
            program: program.to_owned(),
            pid: None,
            pixels: 52,
        }
    }

    fn square(side: u32) -> Vec<u8> {
        let rgba = [200, 100, 0, 255].repeat((side * side) as usize);
        Picture { side, rgba }.png().unwrap()
    }

    const ROUND: &[u8] = br#"<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48">
        <circle cx="24" cy="24" r="24" fill="rgb(200,100,0)"/></svg>"#;

    #[test]
    fn a_program_has_the_icon_of_its_entry_in_the_theme() {
        let rig = Rig::new();
        let without = rig.icons("Mine");
        assert!(rig.locate(&without, "bin/player").is_none(), "no icon yet");
        rig.put("share/icons/hicolor/apps/player.png", &square(52));
        let icons = rig.icons("Mine");
        let player = rig.locate(&icons, "bin/player").unwrap();
        let file = rig.path("share/icons/hicolor/apps/player.png");
        assert_eq!(player.origin, Origin::File(file));
        assert!(rig.locate(&icons, "bin/unknown").is_none());
        let updated = rig
            .path("bin/player (deleted)")
            .to_string_lossy()
            .into_owned();
        assert_eq!(
            icons.locate(&asked(&updated)).unwrap().unwrap().id,
            player.id
        );
    }

    #[test]
    fn whatever_the_icon_comes_from_it_changes_with_that() {
        let rig = Rig::new();
        rig.put("share/icons/hicolor/apps/player.png", &square(52));
        let first = rig.locate(&rig.icons("Mine"), "bin/player").unwrap();
        let state = |theme| {
            let player = rig.locate(&rig.icons(theme), "bin/player").unwrap();
            assert_eq!(player.id, first.id);
            player.state
        };
        assert_eq!(state("Mine"), first.state);
        assert_ne!(state("Other"), first.state);
        rig.put("share/icons/hicolor/apps/player.png", &square(50));
        let with_new_file = state("Mine");
        assert_ne!(with_new_file, first.state);
        rig.put("share/icons/Mine/apps/player.png", &square(50));
        let with_theme = state("Mine");
        assert_ne!(with_theme, with_new_file);
        rig.put(
            "share/applications/player.desktop",
            b"[Desktop Entry]\nExec=player\nIcon=player\nComment=updated\n",
        );
        assert_ne!(state("Mine"), with_theme);
    }

    #[test]
    fn the_desktop_is_read_again_after_half_a_minute() {
        let rig = Rig::new();
        rig.put("share/icons/hicolor/apps/new.png", &square(52));
        let places = rig.places();
        let reads = Arc::new(AtomicU32::new(0));
        let counted = reads.clone();
        let icons = Icons {
            read: Box::new(move || {
                counted.fetch_add(1, Ordering::SeqCst);
                Ok(Desktop::read(&places, String::new()))
            }),
            desktop: Mutex::default(),
        };
        assert!(rig.locate(&icons, "bin/new").is_none());
        rig.put("bin/new", b"");
        rig.put(
            "share/applications/new.desktop",
            b"[Desktop Entry]\nExec=new\nIcon=new\n",
        );
        assert!(rig.locate(&icons, "bin/new").is_none());
        assert_eq!(reads.load(Ordering::SeqCst), 1);
        let mut old = Desktop::read(&rig.places(), String::new());
        old.read_at = Instant::now().checked_sub(FRESH_FOR).unwrap();
        old.catalog = Catalog::default();
        *icons.desktop.lock().unwrap() = Some(Arc::new(old));
        assert!(rig.locate(&icons, "bin/new").is_some());
        assert_eq!(reads.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn a_flatpak_is_found_through_its_process() {
        let rig = Rig::new();
        rig.put(
            "share/icons/hicolor/apps/org.example.Radio.png",
            &square(52),
        );
        rig.put(
            "share/applications/org.example.Radio.desktop",
            b"[Desktop Entry]\nExec=flatpak run org.example.Radio\nIcon=org.example.Radio\n",
        );
        rig.put(
            "proc/7/root/.flatpak-info",
            b"[Application]\nname=org.example.Radio\n",
        );
        symlink("/app/bin/radio-bin", rig.path("proc/7/exe")).unwrap();
        let icons = rig.icons("Mine");
        for pid in [None, Some(7), Some(8)] {
            let asked = Asked {
                pid,
                ..asked("/app/bin/radio-bin")
            };
            assert!(icons.locate(&asked).unwrap().is_some(), "{pid:?}");
        }
    }

    #[test]
    fn the_general_icon_is_told_from_one_of_its_own() {
        let rig = Rig::new();
        assert!(rig.locate(&rig.icons("Mine"), "").is_none());
        rig.put(
            &format!("share/icons/hicolor/apps/{GENERAL}.png"),
            &square(52),
        );
        let icons = rig.icons("Mine");
        let general = rig.locate(&icons, "").unwrap().origin;
        assert!(matches!(icons.draw(&general, 52), Ok(Some(Drawn::Own(_)))));
        rig.put(
            "share/applications/player.desktop",
            format!("[Desktop Entry]\nExec=player\nIcon={GENERAL}\n").as_bytes(),
        );
        let icons = rig.icons("Mine");
        let player = rig.locate(&icons, "bin/player").unwrap().origin;
        assert!(matches!(icons.draw(&player, 52), Ok(Some(Drawn::General))));
    }

    #[test]
    fn a_square_png_is_taken_as_it_is_and_a_huge_one_shrinks() {
        let rig = Rig::new();
        rig.put("a.png", &square(64));
        rig.put("b.png", &square(512));
        assert_eq!(read(&rig.path("a.png"), 104), Ok(square(64)));
        assert_eq!(read(&rig.path("b.png"), 104), Ok(square(104)));
    }

    #[test]
    fn a_drawing_is_read_at_the_size_that_is_wanted() {
        let rig = Rig::new();
        rig.put("round.svg", ROUND);
        let png = read(&rig.path("round.svg"), 104).unwrap();
        let (width, height, rgba) = read_png(&png).unwrap();
        assert_eq!((width, height), (104, 104));
        let middle = (52 * 104 + 52) * 4;
        assert_eq!(rgba[middle..middle + 4], [200, 100, 0, 255]);
        assert_eq!(rgba[3], 0, "nothing in the corner");
    }

    #[test]
    fn a_broken_file_is_an_error_and_not_a_missing_icon() {
        let rig = Rig::new();
        rig.put("a.svg", b"<svg");
        rig.put("a.png", &square(600)[..300]);
        for (file, code) in [
            ("a.svg", "icons.broken"),
            ("a.png", "icons.broken"),
            ("b.png", "icons.unreadable"),
        ] {
            assert_eq!(read(&rig.path(file), 52).unwrap_err().code, code, "{file}");
        }
    }

    #[test]
    fn a_setting_that_is_not_installed_is_no_setting() {
        assert_eq!(setting(c"io.example.missing", c"icon-theme"), None);
        assert_eq!(setting(c"org.gnome.desktop.interface", c"missing"), None);
        assert!(!icon_theme().is_empty());
    }
}
