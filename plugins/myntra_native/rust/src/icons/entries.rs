//! The programs the desktop knows, by the Desktop Entry Specification, and which of
//! them a process belongs to.

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use super::keyfile::keys;

/// Programs that run others, or do nothing. What they have on the desktop, a terminal
/// of Python for one, is not what a script of somebody else is.
const LAUNCHERS: &str = "ash bash bun busybox bwrap csh dash deno dotnet electron env false fish \
    flatpak gjs gjs-console java javaw ksh lua luajit mono mono-sgen node nodejs \
    perl php pkexec pwsh pypy python ruby sh snap snap-confine snap-exec su sudo \
    tclsh toybox true wine wine-preloader wine64-preloader zsh";

/// The ends of folders in which every program of the system can be.
const SHARED: [&str; 7] = ["bin", "games", "lib", "lib64", "libexec", "local", "sbin"];

const DEEPEST: usize = 4;

#[derive(Debug)]
pub struct Entry {
    /// The name of its file, as `org.gnome.Nautilus`.
    id: String,
    pub file: PathBuf,
    /// A name to look for in the theme, or the path of a file, or nothing.
    pub icon: String,
    /// What it starts, with every link followed.
    program: PathBuf,
    /// The same as the entry has it, without the folder.
    command: String,
    wm_class: String,
    /// Words after the program: for a new window, or for one of its pages.
    extras: usize,
    is_hidden: bool,
}

#[derive(Default)]
pub struct Catalog {
    entries: Vec<Entry>,
    /// Where packages put a folder for each program.
    installed: Vec<PathBuf>,
}

impl Catalog {
    /// An entry hides those of the same name in later folders. `search` is where
    /// commands without a folder are.
    pub fn read(folders: &[PathBuf], search: &[PathBuf], installed: &[PathBuf]) -> Self {
        let mut seen = HashSet::new();
        let mut entries = Vec::new();
        for folder in folders {
            let mut files = Vec::new();
            collect(folder, "", DEEPEST, &mut files);
            for (id, file) in files {
                if seen.insert(id.clone())
                    && let Ok(text) = fs::read(&file)
                {
                    let text = String::from_utf8_lossy(&text);
                    entries.extend(Entry::read(id, file, &text, search));
                }
            }
        }
        Self {
            entries,
            installed: installed.to_vec(),
        }
    }

    /// `flatpak` is the app that the process said it is.
    pub fn find(&self, program: &str, flatpak: Option<&str>) -> Option<&Entry> {
        let name = Path::new(program).file_name()?.to_str()?;
        let packaged = flatpak
            .and_then(|app| self.of_flatpak(app))
            .or_else(|| self.of_snap(program, name));
        if packaged.is_some() || is_launcher(name) {
            return packaged;
        }
        let program = followed(Path::new(program));
        self.best(|entry| entry.program == program)
            .or_else(|| self.only(name))
            .or_else(|| self.best(|entry| entry.wm_class.eq_ignore_ascii_case(name)))
            .or_else(|| self.best(|entry| entry.is_called(name)))
            .or_else(|| self.beside(&program))
    }

    fn of_flatpak(&self, app: &str) -> Option<&Entry> {
        let is_part = |entry: &Entry| {
            entry
                .id
                .strip_prefix(app)
                .is_some_and(|rest| rest.starts_with('.'))
        };
        self.best(|entry| entry.id == app)
            .or_else(|| self.best(is_part))
    }

    /// Every entry of a snap has the name of the snap in front.
    fn of_snap(&self, program: &str, name: &str) -> Option<&Entry> {
        let inside = ["/snap/", "/var/lib/snapd/snap/"]
            .iter()
            .find_map(|folder| program.strip_prefix(folder))?;
        let snap = inside.split('/').next().filter(|snap| !snap.is_empty())?;
        let app = |entry: &Entry| {
            let (its_snap, app) = entry.id.split_once('_')?;
            (its_snap == snap).then(|| app.to_owned())
        };
        self.best(|entry| app(entry).is_some_and(|app| app == name))
            .or_else(|| self.best(|entry| app(entry).is_some_and(|app| app == snap)))
            .or_else(|| self.best(|entry| app(entry).is_some()))
    }

    fn only(&self, name: &str) -> Option<&Entry> {
        self.agreed(|entry| {
            entry.command == name || entry.program.file_name().is_some_and(|file| file == name)
        })
    }

    /// What Chrome starts is a script, and the browser is next to it under another name.
    /// So are the other parts of a program that has a folder to itself, which what
    /// somebody downloaded has not.
    fn beside(&self, program: &Path) -> Option<&Entry> {
        let folder = program.parent()?;
        let name = folder.file_name()?.to_str()?;
        let is_installed = |root: &PathBuf| folder != root && folder.starts_with(root);
        if !self.installed.iter().any(is_installed)
            || SHARED.contains(&name)
            || name.ends_with("-linux-gnu")
        {
            return None;
        }
        self.agreed(|entry| entry.program.parent() == Some(folder) && !is_launcher(&entry.command))
    }

    /// None when two different programs would do, because then it says nothing.
    fn agreed(&self, is_it: impl Fn(&Entry) -> bool) -> Option<&Entry> {
        let best = self.best(&is_it)?;
        self.entries
            .iter()
            .filter(|entry| is_it(entry))
            .all(|entry| entry.icon == best.icon)
            .then_some(best)
    }

    /// The one that stands for the whole program rather than for a part of it.
    fn best(&self, is_it: impl Fn(&Entry) -> bool) -> Option<&Entry> {
        self.entries
            .iter()
            .filter(|entry| is_it(entry))
            .min_by_key(|entry| {
                (
                    entry.icon.is_empty(),
                    entry.is_hidden,
                    entry.extras,
                    &entry.id,
                )
            })
    }
}

impl Entry {
    fn read(id: String, file: PathBuf, text: &str, search: &[PathBuf]) -> Option<Self> {
        let mut entry = Self {
            id,
            file,
            icon: String::new(),
            program: PathBuf::new(),
            command: String::new(),
            wm_class: String::new(),
            extras: 0,
            is_hidden: false,
        };
        let own = keys(text)
            .skip_while(|(group, ..)| *group != "Desktop Entry")
            .take_while(|(group, ..)| *group == "Desktop Entry");
        for (_, key, value) in own {
            match key {
                "Type" if value != "Application" => return None,
                "Hidden" if value == "true" => return None,
                "NoDisplay" => entry.is_hidden = value == "true",
                "Icon" => entry.icon = unescaped(value),
                "StartupWMClass" => entry.wm_class = unescaped(value),
                "Exec" => entry.start(&unescaped(value), search),
                _ => {}
            }
        }
        Some(entry)
    }

    fn start(&mut self, exec: &str, search: &[PathBuf]) {
        let words = words(exec);
        let mut words = words.iter().map(String::as_str).peekable();
        if words.next_if(|word| file_name(word) == "env").is_some() {
            while words
                .next_if(|word| word.contains('=') || word.starts_with('-'))
                .is_some()
            {}
        }
        let Some(program) = words.next() else {
            return;
        };
        self.command = file_name(program).to_owned();
        self.extras = words.count();
        let found = if program.contains('/') {
            Some(PathBuf::from(program))
        } else {
            search
                .iter()
                .map(|folder| folder.join(program))
                .find(|file| file.is_file())
        };
        self.program = found.map(|file| followed(&file)).unwrap_or_default();
    }

    /// By all of its name or by what comes after the last dot.
    fn is_called(&self, name: &str) -> bool {
        self.id.eq_ignore_ascii_case(name)
            || self
                .id
                .rsplit_once('.')
                .is_some_and(|(_, last)| last.eq_ignore_ascii_case(name))
    }
}

/// Files further in have the folders in their name, with dashes.
fn collect(folder: &Path, prefix: &str, deeper: usize, into: &mut Vec<(String, PathBuf)>) {
    for file in fs::read_dir(folder).into_iter().flatten().flatten() {
        let name = file.file_name().to_string_lossy().into_owned();
        if let Some(name) = name.strip_suffix(".desktop") {
            into.push((format!("{prefix}{name}"), file.path()));
        } else if deeper > 0 && file.file_type().is_ok_and(|kind| kind.is_dir()) {
            collect(&file.path(), &format!("{prefix}{name}-"), deeper - 1, into);
        }
    }
}

fn is_launcher(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    let plain = name
        .trim_end_matches(|letter: char| letter.is_ascii_digit() || letter == '.' || letter == '-');
    LAUNCHERS.split(' ').any(|launcher| launcher == plain)
}

fn followed(file: &Path) -> PathBuf {
    fs::canonicalize(file).unwrap_or_else(|_| file.to_owned())
}

fn file_name(program: &str) -> &str {
    program.rsplit('/').next().unwrap_or(program)
}

fn unescaped(value: &str) -> String {
    let mut plain = String::with_capacity(value.len());
    let mut letters = value.chars();
    while let Some(letter) = letters.next() {
        if letter != '\\' {
            plain.push(letter);
            continue;
        }
        match letters.next() {
            Some('s') => plain.push(' '),
            Some('n') => plain.push('\n'),
            Some('t') => plain.push('\t'),
            Some('r') => plain.push('\r'),
            Some('\\') | None => plain.push('\\'),
            Some(other) => plain.extend(['\\', other]),
        }
    }
    plain
}

/// A command line in its words, without the places for files and links such as `%U`.
fn words(exec: &str) -> Vec<String> {
    let mut words = Vec::new();
    let mut word: Option<String> = None;
    let mut is_quoted = false;
    let mut letters = exec.chars();
    while let Some(letter) = letters.next() {
        match letter {
            '"' => {
                is_quoted = !is_quoted;
                word.get_or_insert_default();
            }
            '\\' if is_quoted => word.get_or_insert_default().extend(letters.next()),
            letter if letter.is_whitespace() && !is_quoted => words.extend(word.take()),
            letter => word.get_or_insert_default().push(letter),
        }
    }
    words.extend(word);
    words.retain(|word| !(word.len() == 2 && word.starts_with('%')));
    words
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    struct Desktop {
        dir: tempfile::TempDir,
    }

    impl Desktop {
        fn new() -> Self {
            Self {
                dir: tempfile::tempdir().unwrap(),
            }
        }

        fn path(&self, file: &str) -> PathBuf {
            // The temporary folder of a Mac is behind a link.
            self.dir.path().canonicalize().unwrap().join(file)
        }

        fn program(&self, file: &str) -> String {
            let path = self.path(file);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(&path, "").unwrap();
            path.to_string_lossy().into_owned()
        }

        /// The icon has the name of the entry.
        fn entry(&self, file: &str, keys: &str) {
            let path = self.path(file);
            let name = path.file_stem().unwrap().to_string_lossy().into_owned();
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            let text = format!("[Desktop Entry]\nType=Application\nIcon={name}\n{keys}\n");
            fs::write(&path, text).unwrap();
        }

        fn catalog(&self) -> Catalog {
            Catalog::read(
                &[self.path("home"), self.path("system")],
                &[self.path("bin")],
                &["opt", "usr"].map(|folder| self.path(folder)),
            )
        }

        fn icon(&self, program: &str) -> Option<String> {
            let catalog = self.catalog();
            catalog.find(program, None).map(|entry| entry.icon.clone())
        }
    }

    #[test]
    fn a_program_is_found_by_what_an_entry_starts() {
        let desktop = Desktop::new();
        let real = desktop.program("lib/browser/browser-bin");
        fs::create_dir_all(desktop.path("bin")).unwrap();
        symlink(&real, desktop.path("bin/browser")).unwrap();
        let file = desktop.program("opt/File Manager/files");
        desktop.entry("system/web.desktop", "Exec=browser %u");
        desktop.entry(
            "system/files.desktop",
            &format!("Exec=env A=b \"{file}\" --new %U"),
        );
        desktop.entry("system/other.desktop", "Exec=missing");
        assert_eq!(desktop.icon(&real).unwrap(), "web");
        assert_eq!(desktop.icon(&file).unwrap(), "files");
        assert_eq!(desktop.icon("/usr/bin/unknown"), None);
        assert_eq!(desktop.icon("/"), None);
    }

    #[test]
    fn the_entry_for_the_whole_program_comes_before_one_for_a_part() {
        let desktop = Desktop::new();
        let settings = desktop.program("bin/settings");
        desktop.entry(
            "system/a-wifi.desktop",
            "Exec=settings wifi\nNoDisplay=true",
        );
        desktop.entry("system/b-sound.desktop", "Exec=settings --page sound");
        desktop.entry("system/c-settings.desktop", "Exec=settings %U");
        desktop.entry("system/d-settings.desktop", "Exec=settings");
        assert_eq!(desktop.icon(&settings).unwrap(), "c-settings");
    }

    #[test]
    fn a_file_name_counts_only_when_one_program_has_it() {
        let desktop = Desktop::new();
        desktop.program("bin/player");
        desktop.entry("system/music.desktop", "Exec=player");
        assert_eq!(desktop.icon("/usr/lib/player/player").unwrap(), "music");
        desktop.entry("system/video.desktop", "Exec=/opt/video/player");
        assert_eq!(desktop.icon("/usr/lib/player/player"), None);
        let player = desktop.path("bin/player").to_string_lossy().into_owned();
        assert_eq!(desktop.icon(&player).unwrap(), "music");
    }

    #[test]
    fn two_entries_of_one_program_are_no_reason_to_give_up() {
        let desktop = Desktop::new();
        desktop.entry("system/code.desktop", "Exec=/opt/code/bin/code");
        desktop.entry(
            "system/code-links.desktop",
            "Exec=/opt/code/bin/code --open-url\nNoDisplay=true\nIcon=code",
        );
        assert_eq!(desktop.icon("/opt/code/code").unwrap(), "code");
    }

    #[test]
    fn a_program_is_found_by_the_class_of_its_window() {
        let desktop = Desktop::new();
        desktop.entry(
            "system/org.example.editor.desktop",
            "Exec=/usr/bin/launch-editor\nStartupWMClass=Editor-Bin",
        );
        assert_eq!(
            desktop.icon("/usr/lib/editor/editor-bin").unwrap(),
            "org.example.editor"
        );
    }

    #[test]
    fn a_program_is_found_by_the_name_of_the_entry() {
        let desktop = Desktop::new();
        desktop.entry("system/org.gnome.Nautilus.desktop", "Exec=start-files");
        desktop.entry("system/Plain.desktop", "Exec=start-plain");
        assert_eq!(
            desktop.icon("/usr/libexec/nautilus").unwrap(),
            "org.gnome.Nautilus"
        );
        assert_eq!(desktop.icon("/usr/libexec/plain").unwrap(), "Plain");
        assert_eq!(desktop.icon("/usr/libexec/gnome"), None);
    }

    #[test]
    fn a_program_in_the_folder_of_another_belongs_to_it() {
        let desktop = Desktop::new();
        let script = desktop.program("opt/web/web-browser");
        fs::create_dir_all(desktop.path("bin")).unwrap();
        symlink(&script, desktop.path("bin/web-stable")).unwrap();
        desktop.entry("system/web.desktop", "Exec=web-stable %U");
        desktop.entry("system/web-more.desktop", "Exec=web-stable --x\nIcon=web");
        let icon = |file: &str| desktop.icon(&desktop.program(file));
        assert_eq!(icon("opt/web/engine").unwrap(), "web");
        assert_eq!(icon("opt/other/engine"), None);
        assert_eq!(icon("opt/web/python3"), None);
        for shared in ["usr/bin", "usr/libexec", "usr/lib/x86_64-linux-gnu"] {
            desktop.program(&format!("{shared}/shown"));
            let exec = desktop.path(shared).join("shown");
            desktop.entry("system/shown.desktop", &format!("Exec={}", exec.display()));
            assert_eq!(icon(&format!("{shared}/engine")), None, "{shared}");
        }
        for other in ["opt", "home/Downloads"] {
            let exec = desktop.program(&format!("{other}/shown"));
            desktop.entry("system/shown.desktop", &format!("Exec={exec}"));
            assert_eq!(icon(&format!("{other}/engine")), None, "{other}");
        }
        let nothing = desktop.program("usr/lib/tools/false");
        desktop.entry("system/agent.desktop", &format!("Exec={nothing}"));
        assert_eq!(icon("usr/lib/tools/false"), None);
        assert_eq!(icon("usr/lib/tools/cat"), None);
        desktop.program("opt/web/player");
        let player = desktop.path("opt/web/player");
        desktop.entry(
            "system/player.desktop",
            &format!("Exec={}", player.display()),
        );
        assert_eq!(icon("opt/web/engine"), None, "now there are two");
    }

    #[test]
    fn what_runs_other_programs_has_no_icon() {
        let desktop = Desktop::new();
        for name in [
            "python",
            "python3",
            "python3.13",
            "node",
            "java",
            "perl5.40.1",
            "ruby3.3",
            "php8.4",
            "lua5.4",
            "wine64",
            "wine-preloader",
            "wine64-preloader",
            "sh",
            "bash",
            "env",
            "sudo",
            "electron",
            "electron34",
            "flatpak",
            "snap",
            "gjs-console",
        ] {
            let program = desktop.program(&format!("bin/{name}"));
            desktop.entry(&format!("system/{name}.desktop"), &format!("Exec={name}"));
            assert_eq!(desktop.icon(&program), None, "{name}");
        }
        for name in [
            "nodepad",
            "shell",
            "envision",
            "pythonista",
            "snapper",
            "7z",
        ] {
            let program = desktop.program(&format!("bin/{name}"));
            desktop.entry(&format!("system/{name}.desktop"), &format!("Exec={name}"));
            assert_eq!(desktop.icon(&program).unwrap(), name);
        }
    }

    #[test]
    fn a_snap_is_found_by_its_folder() {
        let desktop = Desktop::new();
        desktop.entry("system/browser_help.desktop", "Exec=x");
        desktop.entry("system/browser_browser.desktop", "Exec=x");
        desktop.entry("system/suite_writer.desktop", "Exec=x");
        desktop.entry("system/browserlike_other.desktop", "Exec=x");
        let icon = |program: &str| desktop.icon(program).unwrap_or_default();
        assert_eq!(icon("/snap/browser/5/usr/lib/engine"), "browser_browser");
        assert_eq!(icon("/snap/browser/5/usr/bin/help"), "browser_help");
        assert_eq!(icon("/snap/browser/5/bin/python3.12"), "browser_browser");
        assert_eq!(icon("/var/lib/snapd/snap/suite/1/soffice"), "suite_writer");
        assert_eq!(icon("/snap/unknown/5/usr/bin/thing"), "");
    }

    #[test]
    fn a_flatpak_is_found_by_what_it_says_it_is() {
        let desktop = Desktop::new();
        desktop.entry("system/org.example.Suite.Writer.desktop", "Exec=x");
        desktop.entry("system/org.example.Player.desktop", "Exec=x");
        desktop.entry("system/org.example.PlayerTwo.desktop", "Exec=x");
        let catalog = desktop.catalog();
        let icon = |app| {
            catalog
                .find("/app/bin/python3", Some(app))
                .map(|entry| &entry.icon)
        };
        assert_eq!(icon("org.example.Player").unwrap(), "org.example.Player");
        assert_eq!(
            icon("org.example.Suite").unwrap(),
            "org.example.Suite.Writer"
        );
        assert_eq!(icon("org.example.Play"), None);
    }

    #[test]
    fn an_entry_of_the_user_hides_that_of_the_system() {
        let desktop = Desktop::new();
        for name in ["a", "b", "kde-c"] {
            desktop.program(&format!("bin/{name}"));
        }
        desktop.entry("system/a.desktop", "Exec=a");
        desktop.entry("home/a.desktop", "Exec=a\nIcon=mine");
        desktop.entry("system/b.desktop", "Exec=b");
        desktop.entry("home/b.desktop", "Exec=b\nHidden=true");
        desktop.entry("system/kde/c.desktop", "Exec=kde-c");
        desktop.entry("home/kde-c.desktop", "Exec=kde-c\nIcon=mine");
        let icon =
            |name: &str| desktop.icon(&desktop.path(&format!("bin/{name}")).to_string_lossy());
        assert_eq!(icon("a").unwrap(), "mine");
        let a = desktop.path("bin/a");
        let catalog = desktop.catalog();
        let entry = catalog.find(&a.to_string_lossy(), None).unwrap();
        assert_eq!(entry.file, desktop.path("home/a.desktop"));
        assert_eq!(icon("b"), None);
        assert_eq!(icon("kde-c").unwrap(), "mine");
    }

    #[test]
    fn only_the_entry_itself_is_read() {
        let desktop = Desktop::new();
        let program = desktop.program("bin/a");
        desktop.entry(
            "system/a.desktop",
            "Exec=a\nIcon[de]=falsch\n[Desktop Action new]\nIcon=new\nExec=other",
        );
        desktop.entry("system/link.desktop", "Type=Link\nExec=a");
        assert_eq!(desktop.icon(&program).unwrap(), "a");
        assert_eq!(desktop.catalog().entries.len(), 1);
    }

    #[test]
    fn a_command_line_is_taken_apart_as_the_specification_says() {
        for (exec, expected) in [
            ("browser %u", vec!["browser"]),
            ("  a   -b\t%F ", vec!["a", "-b"]),
            (r#""/opt/a b/c" --x"#, vec!["/opt/a b/c", "--x"]),
            (r#""a \"b\" \$c \\" d"#, vec![r#"a "b" $c \"#, "d"]),
            (r#"a "" 100%"#, vec!["a", "", "100%"]),
            ("", vec![]),
        ] {
            assert_eq!(words(exec), expected, "{exec}");
        }
        assert_eq!(unescaped(r"a\sb\\c\x"), r"a b\c\x");
    }
}
