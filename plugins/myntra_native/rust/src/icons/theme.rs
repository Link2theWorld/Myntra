//! Where a theme keeps the file of an icon, by the Icon Theme Specification. Of the
//! sizes there are it takes the nearest that is large enough, where the specification
//! would take a smaller one that is nearer.

use std::cmp::Reverse;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use super::keyfile::keys;

/// Every theme falls back on this one.
const LAST: &str = "hicolor";
const ENDINGS: [&str; 3] = ["png", "svg", "xpm"];

#[derive(Default)]
pub struct Themes {
    /// The theme, those it builds on, and the last one.
    themes: Vec<Vec<Folder>>,
    /// For files that belong to no theme.
    loose: Vec<PathBuf>,
}

/// One folder that is there. Sizes are in pixels.
struct Folder {
    path: PathBuf,
    smallest: u32,
    largest: u32,
}

impl Folder {
    fn penalty(&self, pixels: u32) -> impl Ord + use<> {
        let over = self.smallest.saturating_sub(pixels);
        let under = pixels.saturating_sub(self.largest);
        (under, over)
    }
}

impl Themes {
    /// `bases` are the folders that themes are in, `others` more themes to fall back on.
    pub fn read(name: &str, others: &[&str], bases: &[PathBuf], pixmaps: &[PathBuf]) -> Self {
        let mut names = HashSet::new();
        let mut themes = Vec::new();
        for name in [name, LAST].iter().chain(others) {
            add(name, bases, &mut names, &mut themes);
        }
        Self {
            themes,
            loose: bases.iter().chain(pixmaps).cloned().collect(),
        }
    }

    /// `icon` is a name, or the path of a file.
    pub fn find(&self, icon: &str, pixels: u32) -> Option<PathBuf> {
        if icon.starts_with('/') {
            let file = PathBuf::from(icon);
            return file.is_file().then_some(file);
        }
        let icon = ENDINGS
            .iter()
            .find_map(|ending| icon.strip_suffix(ending)?.strip_suffix('.'))
            .unwrap_or(icon);
        if icon.is_empty() || icon.contains('/') {
            return None;
        }
        self.themes
            .iter()
            .find_map(|folders| {
                let mut folders: Vec<_> = folders.iter().collect();
                folders.sort_by_key(|folder| folder.penalty(pixels));
                folders
                    .iter()
                    .find_map(|folder| file_in(&folder.path, icon))
            })
            .or_else(|| self.loose.iter().find_map(|folder| file_in(folder, icon)))
    }
}

fn file_in(folder: &Path, icon: &str) -> Option<PathBuf> {
    ENDINGS
        .iter()
        .map(|ending| folder.join(format!("{icon}.{ending}")))
        .find(|file| file.is_file())
}

fn add(name: &str, bases: &[PathBuf], names: &mut HashSet<String>, themes: &mut Vec<Vec<Folder>>) {
    if name.contains('/') || !names.insert(name.to_owned()) {
        return;
    }
    let homes: Vec<_> = bases
        .iter()
        .map(|base| base.join(name))
        .filter(|home| home.is_dir())
        .collect();
    let index = homes
        .iter()
        .find_map(|home| fs::read_to_string(home.join("index.theme")).ok());
    let Some(index) = index else {
        return;
    };
    let described = Described::all(&index);
    themes.push(
        described
            .iter()
            .flat_map(|folder| homes.iter().map(move |home| folder.at(home)))
            .filter(|folder| folder.path.is_dir())
            .collect(),
    );
    let parents = keys(&index).find(|(group, key, _)| *group == "Icon Theme" && *key == "Inherits");
    for parent in parents.into_iter().flat_map(|(.., names)| names.split(',')) {
        // The last one has its turn after all the others.
        if parent.trim() != LAST {
            add(parent.trim(), bases, names, themes);
        }
    }
}

/// A folder as the index of a theme describes it.
struct Described<'a> {
    name: &'a str,
    size: u32,
    scale: u32,
    smallest: Option<u32>,
    largest: Option<u32>,
    threshold: u32,
    kind: &'a str,
}

impl<'a> Described<'a> {
    fn all(index: &'a str) -> Vec<Self> {
        let mut listed = HashSet::new();
        let mut all: Vec<Self> = Vec::new();
        for (group, key, value) in keys(index) {
            if group == "Icon Theme" {
                if matches!(key, "Directories" | "ScaledDirectories") {
                    listed.extend(value.split(',').map(str::trim));
                }
                continue;
            }
            if all.last().is_none_or(|last| last.name != group) {
                all.push(Self {
                    name: group,
                    size: 0,
                    scale: 1,
                    smallest: None,
                    largest: None,
                    threshold: 2,
                    kind: "Threshold",
                });
            }
            let Some(folder) = all.last_mut() else {
                continue;
            };
            let number = value.parse().ok();
            match key {
                "Size" => folder.size = number.unwrap_or(folder.size),
                "Scale" => folder.scale = number.unwrap_or(folder.scale),
                "MinSize" => folder.smallest = number,
                "MaxSize" => folder.largest = number,
                "Threshold" => folder.threshold = number.unwrap_or(folder.threshold),
                "Type" => folder.kind = value,
                _ => {}
            }
        }
        all.retain(|folder| folder.size > 0 && listed.contains(folder.name));
        all.sort_by_key(|folder| Reverse(folder.scale == 1));
        all
    }

    fn at(&self, theme: &Path) -> Folder {
        let (smallest, largest) = match self.kind {
            "Fixed" => (self.size, self.size),
            "Scalable" => (
                self.smallest.unwrap_or(self.size),
                self.largest.unwrap_or(self.size),
            ),
            _ => (
                self.size.saturating_sub(self.threshold),
                self.size + self.threshold,
            ),
        };
        Folder {
            path: theme.join(self.name),
            smallest: smallest * self.scale,
            largest: largest * self.scale,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Icons {
        dir: tempfile::TempDir,
    }

    impl Icons {
        fn new() -> Self {
            let icons = Self {
                dir: tempfile::tempdir().unwrap(),
            };
            icons.theme("system/hicolor", "", "Inherits=\n");
            icons.theme("system/Base", "", "Inherits=hicolor\n");
            icons.theme("system/Mine", "", "Inherits=Base, missing\n");
            icons
        }

        fn theme(&self, theme: &str, more: &str, head: &str) {
            let index = format!(
                "[Icon Theme]\nName=x\n{head}\
                 Directories=16/apps,48/apps,scalable/apps,256/apps\n\
                 ScaledDirectories=48@2/apps\n\n\
                 [16/apps]\nSize=16\nType=Fixed\n\n\
                 [48/apps]\nSize=48\nType=Threshold\n\n\
                 [48@2/apps]\nSize=48\nScale=2\nType=Fixed\n\n\
                 [scalable/apps]\nSize=128\nMinSize=100\nMaxSize=200\nType=Scalable\n\n\
                 [256/apps]\nSize=256\nType=Fixed\n\n\
                 [unlisted]\nSize=52\nType=Fixed\n{more}"
            );
            self.put(&format!("{theme}/index.theme"), &index);
        }

        fn put(&self, file: &str, content: &str) {
            let path = self.dir.path().join(file);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, content).unwrap();
        }

        fn find(&self, icon: &str, pixels: u32) -> Option<String> {
            let root = self.dir.path();
            let bases = [root.join("home"), root.join("system")];
            let themes = Themes::read("Mine", &["Spare"], &bases, &[root.join("pixmaps")]);
            let file = themes.find(icon, pixels)?;
            let file = file.strip_prefix(root).unwrap();
            Some(file.to_string_lossy().into_owned())
        }
    }

    #[test]
    fn the_nearest_size_that_is_large_enough_is_taken() {
        let icons = Icons::new();
        for folder in ["16", "48", "48@2", "256", "unlisted"] {
            icons.put(&format!("system/Mine/{folder}/apps/a.png"), "");
        }
        icons.put("system/Mine/unlisted/a.png", "");
        let find = |pixels| icons.find("a", pixels).unwrap();
        assert_eq!(find(16), "system/Mine/16/apps/a.png");
        assert_eq!(find(32), "system/Mine/48/apps/a.png");
        assert_eq!(find(50), "system/Mine/48/apps/a.png");
        assert_eq!(find(52), "system/Mine/48@2/apps/a.png");
        assert_eq!(find(104), "system/Mine/256/apps/a.png");
        icons.put("system/Mine/scalable/apps/a.svg", "");
        assert_eq!(find(104), "system/Mine/scalable/apps/a.svg");
    }

    #[test]
    fn a_smaller_one_is_better_than_none() {
        let icons = Icons::new();
        icons.put("system/Mine/16/apps/a.png", "");
        icons.put("system/Mine/48/apps/a.png", "");
        assert_eq!(icons.find("a", 256).unwrap(), "system/Mine/48/apps/a.png");
    }

    #[test]
    fn a_theme_comes_before_those_it_builds_on() {
        let icons = Icons::new();
        icons.put("system/hicolor/48/apps/a.png", "");
        assert_eq!(icons.find("a", 48).unwrap(), "system/hicolor/48/apps/a.png");
        icons.put("system/Base/256/apps/a.png", "");
        assert_eq!(icons.find("a", 48).unwrap(), "system/Base/256/apps/a.png");
        icons.put("system/Mine/16/apps/a.xpm", "");
        assert_eq!(icons.find("a", 48).unwrap(), "system/Mine/16/apps/a.xpm");
    }

    #[test]
    fn a_file_of_the_user_goes_into_the_theme_of_the_system() {
        let icons = Icons::new();
        icons.put("system/hicolor/48/apps/a.png", "");
        icons.put("home/hicolor/48/apps/a.png", "");
        assert_eq!(icons.find("a", 48).unwrap(), "home/hicolor/48/apps/a.png");
    }

    #[test]
    fn what_belongs_to_no_theme_comes_last() {
        let icons = Icons::new();
        icons.theme("system/Spare", "", "");
        icons.put("pixmaps/a.xpm", "");
        assert_eq!(icons.find("a", 48).unwrap(), "pixmaps/a.xpm");
        assert_eq!(icons.find("a.png", 48).unwrap(), "pixmaps/a.xpm");
        icons.put("system/Spare/48/apps/a.png", "");
        assert_eq!(icons.find("a", 48).unwrap(), "system/Spare/48/apps/a.png");
    }

    #[test]
    fn a_path_is_the_file_itself() {
        let icons = Icons::new();
        icons.put("opt/a.svg", "");
        let file = icons.dir.path().join("opt/a.svg");
        assert_eq!(
            icons.find(&file.to_string_lossy(), 48).unwrap(),
            "opt/a.svg"
        );
        for other in ["/missing.png", "../opt/a", "", "missing"] {
            assert_eq!(icons.find(other, 48), None, "{other}");
        }
    }

    #[test]
    fn themes_that_build_on_each_other_come_to_an_end() {
        let icons = Icons::new();
        icons.theme("system/Base", "", "Inherits=Mine,Base\n");
        assert_eq!(icons.find("a", 48), None);
    }
}
