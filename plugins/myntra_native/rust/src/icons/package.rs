//! Where a program from the Microsoft Store has its icon: among the pictures of its
//! package, in one of the many versions each of them comes in.

use super::picture::Picture;
use super::system::LARGEST;

/// How large the smaller of the two logos is without a scale.
const APP_LOGO: u32 = 44;
const PACKAGE_LOGO: u32 = 50;

/// The folders of Windows that hold nothing but packages.
const SHELVES: [&str; 2] = ["windowsapps", "systemapps"];

/// The folder of the package a program is in, and the way from there to the program.
pub fn split(program: &str) -> Option<(&str, &str)> {
    let mut start = 0;
    let mut is_next = false;
    for part in program.split(['\\', '/']) {
        let end = start + part.len();
        if is_next {
            let inside = program.get(end + 1..)?;
            return (!part.is_empty() && !inside.is_empty()).then(|| (&program[..end], inside));
        }
        is_next = SHELVES.contains(&part.to_ascii_lowercase().as_str());
        start = end + 1;
    }
    None
}

/// A logo by the name the package gives it, which is not that of any file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Logo {
    pub file: String,
    /// Its size at a scale of 100.
    pub size: u32,
    pub plate: Option<Colour>,
}

/// Red, green and blue.
pub type Colour = [u8; 3];

/// What the manifest of a package says about its logos.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Manifest {
    pub package: Option<String>,
    pub apps: Vec<App>,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct App {
    pub program: String,
    pub logo: String,
    /// Behind the logo, as `#1a2b3c` or `transparent`.
    pub background: String,
}

impl Manifest {
    /// The logo of the program, and then that of the package.
    pub fn logos(&self, inside: &str) -> impl Iterator<Item = Logo> {
        let app = self
            .apps
            .iter()
            .find(|app| is_same_path(&app.program, inside))
            .map(|app| Logo {
                file: app.logo.clone(),
                size: APP_LOGO,
                plate: colour(&app.background),
            });
        let package = self.package.iter().map(|logo| Logo {
            file: logo.clone(),
            size: PACKAGE_LOGO,
            plate: None,
        });
        app.into_iter().chain(package)
    }
}

fn colour(text: &str) -> Option<Colour> {
    let number = u32::from_str_radix(text.strip_prefix('#')?, 16).ok()?;
    let [_, red, green, blue] = number.to_be_bytes();
    (text.len() == 7).then_some([red, green, blue])
}

/// Some logos are a drawing in white alone, for the taskbar and the coloured tiles of
/// Windows, and nobody would see them on white. Gives such a one, and one in black, a
/// plate of its own; everything else is left as it is.
pub fn with_plate(side: u32, rgba: &[u8], plate: Option<Colour>) -> Option<Picture> {
    let pixels = rgba.as_chunks().0;
    let drawn = |&&[_, _, _, alpha]: &&[u8; 4]| alpha > 127;
    let all = |is_so: fn(u8) -> bool| {
        let mut drawn = pixels.iter().filter(drawn);
        drawn.all(|[red, green, blue, _]| is_so(*red) && is_so(*green) && is_so(*blue))
    };
    if pixels.iter().filter(drawn).count() * 10 > pixels.len() * 9 {
        return None;
    }
    let usual = if all(|part| part >= 225) {
        [64, 64, 64]
    } else if all(|part| part <= 30) {
        [240, 240, 240]
    } else {
        return None;
    };
    let is_light = |colour: Colour| colour.iter().map(|&part| u32::from(part)).sum::<u32>() > 384;
    let plate = plate
        .filter(|&plate| is_light(plate) == is_light(usual))
        .unwrap_or(usual);
    let margin = (LARGEST.min(side * 3 / 2).saturating_sub(side) / 2) as usize;
    let side = side as usize;
    let wide = side + margin * 2;
    let [red, green, blue] = plate;
    let mut plated = [red, green, blue, 255].repeat(wide * wide);
    for (row, line) in pixels.chunks_exact(side).enumerate() {
        let start = ((row + margin) * wide + margin) * 4;
        let under = plated[start..].as_chunks_mut::<4>().0;
        for (under, over) in under.iter_mut().zip(line) {
            let alpha = u32::from(over[3]);
            for (under, over) in under.iter_mut().zip(&over[..3]) {
                let mixed = u32::from(*over) * alpha + u32::from(*under) * (255 - alpha);
                *under = (mixed / 255) as u8;
            }
        }
    }
    Some(Picture {
        side: wide as u32,
        rgba: plated,
    })
}

fn is_same_path(one: &str, other: &str) -> bool {
    let plain = |path: &str| path.replace('/', "\\").to_lowercase();
    plain(one) == plain(other)
}

/// The versions of a logo from the best to the worst, out of the files in its folder.
/// A file in a folder inside, such as `scale-200`, has that folder in its name. What
/// would have to be more than twice as large comes after all that would not.
pub fn versions<'a>(logo: &Logo, files: &'a [String], pixels: u32) -> Vec<&'a str> {
    let name = logo.file.rsplit(['\\', '/']).next().unwrap_or_default();
    let Some((stem, ending)) = name.rsplit_once('.') else {
        return Vec::new();
    };
    let mut versions: Vec<_> = files
        .iter()
        .filter_map(|file| Some((Version::read(file, stem, ending, logo.size)?, file.as_str())))
        .collect();
    versions.sort_by_key(|(version, _)| version.penalty(pixels));
    versions.into_iter().map(|(_, file)| file).collect()
}

#[derive(Default)]
struct Version {
    /// Drawn for one size, to its very edge. The others leave room around them.
    is_for_a_size: bool,
    plate: Plate,
    is_for_a_language: bool,
    pixels: u32,
}

#[derive(Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord)]
enum Plate {
    /// Nothing behind it, for a dark taskbar and everywhere else.
    Without,
    WithoutOnLight,
    #[default]
    With,
}

impl Version {
    fn read(file: &str, stem: &str, ending: &str, size: u32) -> Option<Self> {
        let (folder, file) = match file.rsplit_once(['\\', '/']) {
            Some((folder, file)) => (Some(folder), file),
            None => (None, file),
        };
        let (name, found) = file.rsplit_once('.')?;
        let (name, version) = match name.get(..stem.len()) {
            Some(start) if name.len() > stem.len() => {
                (start, Some(name[stem.len()..].strip_prefix('.')?))
            }
            _ => (name, None),
        };
        if !name.eq_ignore_ascii_case(stem) || !found.eq_ignore_ascii_case(ending) {
            return None;
        }
        let mut read = Self {
            pixels: size,
            ..Self::default()
        };
        for part in [folder, version].into_iter().flatten() {
            read.take(part, size)?;
        }
        Some(read)
    }

    fn take(&mut self, parts: &str, size: u32) -> Option<()> {
        for part in parts.split('_') {
            let (what, value) = part.split_once('-')?;
            let value = value.to_ascii_lowercase();
            match what.to_ascii_lowercase().as_str() {
                "targetsize" => {
                    self.is_for_a_size = true;
                    self.pixels = value.parse().ok()?;
                }
                "scale" => self.pixels = size * value.parse::<u32>().ok()? / 100,
                "altform" => match value.as_str() {
                    "unplated" => self.plate = Plate::Without,
                    "lightunplated" => self.plate = Plate::WithoutOnLight,
                    _ => {}
                },
                "contrast" if value != "standard" => return None,
                "language" | "lang" => self.is_for_a_language = true,
                "contrast" | "theme" | "layoutdirection" | "layoutdir" | "config"
                | "homeregion" | "dxfeaturelevel" => {}
                _ => return None,
            }
        }
        Some(())
    }

    fn penalty(&self, pixels: u32) -> impl Ord + use<> {
        (
            self.pixels * 2 < pixels,
            !self.is_for_a_size,
            self.plate,
            self.is_for_a_language,
            self.pixels < pixels,
            self.pixels.abs_diff(pixels),
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn logo(file: &str) -> Logo {
        Logo {
            file: file.to_owned(),
            size: APP_LOGO,
            plate: None,
        }
    }

    fn best(files: &[&str], pixels: u32) -> Option<String> {
        let files: Vec<_> = files.iter().map(|&file| file.to_owned()).collect();
        versions(&logo(r"Assets\AppList.png"), &files, pixels)
            .first()
            .map(|&file| file.to_owned())
    }

    #[test]
    fn a_program_is_looked_for_by_the_whole_way_inside_its_package() {
        let terminal =
            r"C:\Program Files\WindowsApps\Some.Terminal_1.2.3.0_x64__8wekyb\App\Terminal.exe";
        let (package, inside) = split(terminal).unwrap();
        assert!(package.ends_with("Some.Terminal_1.2.3.0_x64__8wekyb"));
        assert_eq!(inside, r"App\Terminal.exe");
        assert_eq!(
            split("D:/windowsapps/a_1/b.exe"),
            Some(("D:/windowsapps/a_1", "b.exe"))
        );
        assert!(split(r"C:\Windows\SystemApps\Some.Search_cw5n1h\Search.exe").is_some());
        for other in [
            r"C:\Windows\notepad.exe",
            r"C:\Program Files\WindowsApps\a.exe",
            r"C:\Program Files\WindowsApps\",
            r"C:\MyWindowsApps\a_1\b.exe",
            "",
        ] {
            assert_eq!(split(other), None, "{other}");
        }
    }

    #[test]
    fn a_package_can_hold_several_programs() {
        let app = |program: &str, logo: &str| App {
            program: program.to_owned(),
            logo: logo.to_owned(),
            background: "#1a2b3c".to_owned(),
        };
        let manifest = Manifest {
            package: Some("Store.png".to_owned()),
            apps: vec![
                app(r"One\App.exe", "One.png"),
                app(r"Two\App.exe", "Two.png"),
            ],
        };
        let logos = |inside| -> Vec<_> { manifest.logos(inside).map(|logo| logo.file).collect() };
        assert_eq!(logos(r"two\APP.exe"), ["Two.png", "Store.png"]);
        assert_eq!(logos("One/App.exe"), ["One.png", "Store.png"]);
        assert_eq!(logos("App.exe"), ["Store.png"]);
        assert_eq!(Manifest::default().logos("App.exe").count(), 0);
    }

    #[test]
    fn a_picture_for_a_size_comes_before_a_scaled_one() {
        let files = [
            "AppList.scale-400.png",
            "AppList.targetsize-16.png",
            "AppList.targetsize-48.png",
            "AppList.targetsize-256.png",
        ];
        assert_eq!(best(&files, 104).unwrap(), "AppList.targetsize-256.png");
        assert_eq!(best(&files, 48).unwrap(), "AppList.targetsize-48.png");
        assert_eq!(best(&files, 17).unwrap(), "AppList.targetsize-48.png");
        assert_eq!(best(&files[..3], 96).unwrap(), "AppList.targetsize-48.png");
    }

    #[test]
    fn a_picture_for_a_much_smaller_size_is_no_better_than_a_scaled_one() {
        let files = ["AppList.scale-400.png", "AppList.targetsize-48.png"];
        assert_eq!(best(&files, 104).unwrap(), files[0]);
        assert_eq!(best(&files[1..], 104).unwrap(), files[1]);
    }

    #[test]
    fn a_picture_without_a_plate_comes_before_one_with() {
        let files = [
            "AppList.targetsize-256.png",
            "AppList.targetsize-256_altform-lightunplated.png",
            "AppList.targetsize-64_altform-unplated.png",
        ];
        assert_eq!(best(&files, 104).unwrap(), files[2]);
        assert_eq!(best(&files[..2], 104).unwrap(), files[1]);
    }

    #[test]
    fn among_scaled_ones_100_is_the_size_of_the_logo() {
        let files = [
            "AppList.scale-100.png",
            "AppList.scale-125.png",
            "AppList.scale-200.png",
            "AppList.scale-400.png",
        ];
        assert_eq!(best(&files, 44).unwrap(), files[0]);
        assert_eq!(best(&files, 52).unwrap(), files[1]);
        assert_eq!(best(&files, 104).unwrap(), files[3]);
        assert_eq!(best(&files, 256).unwrap(), files[3]);
        assert_eq!(best(&["AppList.png", files[1]], 44).unwrap(), "AppList.png");
    }

    #[test]
    fn a_picture_for_high_contrast_and_one_of_another_logo_are_left_alone() {
        for file in [
            "AppList.contrast-black_targetsize-48.png",
            "AppList.targetsize-48_contrast-white.png",
            r"contrast-black\AppList.targetsize-48.png",
            "AppList.targetsize-48.jpg",
            "AppListWide.targetsize-48.png",
            "AppList.badge.png",
            "AppList",
            "App.png",
            r"Other\AppList.png",
        ] {
            assert_eq!(best(&[file], 48), None, "{file}");
        }
        assert!(best(&["AppList.contrast-standard.png"], 48).is_some());
    }

    #[test]
    fn what_a_folder_says_counts_for_the_files_in_it() {
        let files = [r"scale-100\applist.PNG", r"scale-200\AppList.png"];
        assert_eq!(best(&files, 88).unwrap(), files[1]);
        assert_eq!(best(&files, 40).unwrap(), files[0]);
    }

    #[test]
    fn a_picture_with_words_in_some_language_is_the_last_choice() {
        let files = ["AppList.language-ja_scale-200.png", "AppList.scale-100.png"];
        assert_eq!(best(&files, 88).unwrap(), files[1]);
    }

    #[test]
    fn a_plate_has_the_colour_that_the_manifest_says() {
        for (text, expected) in [
            ("#1a2B3c", Some([0x1a, 0x2b, 0x3c])),
            ("transparent", None),
            ("#1a2b3", None),
            ("#1a2b3c4d", None),
            ("", None),
        ] {
            assert_eq!(colour(text), expected, "{text}");
        }
    }

    const NOTHING: [u8; 4] = [0; 4];

    /// Four by four, with the drawing in the first row.
    fn drawing(row: [[u8; 4]; 4]) -> Vec<u8> {
        let mut rgba = row.concat();
        rgba.extend(NOTHING.repeat(12));
        rgba
    }

    #[test]
    fn a_drawing_in_white_alone_gets_a_plate() {
        let white = [255, 255, 255, 255];
        let rgba = drawing([white, white, [255, 255, 255, 128], NOTHING]);
        let plated = with_plate(4, &rgba, Some([0, 0, 200])).unwrap();
        assert_eq!(plated.side, 6);
        let at = |x: usize, y: usize| &plated.rgba[(y * 6 + x) * 4..][..4];
        assert_eq!(at(0, 0), [0, 0, 200, 255]);
        assert_eq!(at(1, 1), white);
        assert_eq!(at(3, 1), [128, 128, 227, 255]);
        assert_eq!(at(4, 1), [0, 0, 200, 255]);
        for plate in [None, Some([255, 255, 255])] {
            let plated = with_plate(4, &rgba, plate).unwrap();
            assert_eq!(
                plated.rgba[..4],
                [64, 64, 64, 255],
                "white on white is no use"
            );
        }
    }

    #[test]
    fn a_drawing_in_black_alone_gets_a_light_one() {
        let rgba = drawing([[0, 0, 0, 255]; 4]);
        let plated = with_plate(4, &rgba, Some([0, 0, 0])).unwrap();
        assert_eq!(plated.rgba[..4], [240, 240, 240, 255]);
    }

    #[test]
    fn an_icon_that_can_be_seen_stays_as_it_is() {
        let white = [255, 255, 255, 255];
        assert_eq!(with_plate(4, &drawing([[200, 30, 30, 255]; 4]), None), None);
        let two = drawing([white, white, [0, 0, 0, 255], NOTHING]);
        assert_eq!(with_plate(4, &two, None), None);
        assert_eq!(with_plate(4, &white.repeat(16), None), None, "it has one");
    }

    #[test]
    fn a_plate_does_not_make_an_icon_too_large() {
        let mut rgba = NOTHING.repeat(256 * 256);
        rgba[..4].fill(255);
        assert_eq!(with_plate(256, &rgba, None).unwrap().side, 256);
        let rgba = &rgba[..200 * 200 * 4];
        assert_eq!(with_plate(200, rgba, None).unwrap().side, 256);
    }
}
