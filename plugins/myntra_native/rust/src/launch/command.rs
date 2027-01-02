//! Command lines as Windows keeps them in the registry.

use std::path::{Path, PathBuf};

use super::start::AT_LOGIN;

pub fn at_login(program: &Path) -> String {
    format!(r#""{}" {AT_LOGIN}"#, program.display())
}

pub fn for_links(program: &Path) -> String {
    format!(r#""{}" "%1""#, program.display())
}

/// The program a command line starts. Older versions wrote their path as it is, with
/// no quotes around the spaces in it.
pub fn program(command: &str) -> Option<PathBuf> {
    let command = command.trim();
    let program = match command.strip_prefix('"') {
        Some(rest) => rest.split('"').next().unwrap_or_default(),
        None => unquoted(command),
    };
    (!program.is_empty()).then(|| PathBuf::from(program))
}

fn unquoted(command: &str) -> &str {
    let lower = command.to_ascii_lowercase();
    lower
        .match_indices(".exe")
        .map(|(at, ending)| at + ending.len())
        .find(|&end| command[end..].is_empty() || command[end..].starts_with([' ', '\t']))
        .map_or_else(
            || command.split([' ', '\t']).next().unwrap_or_default(),
            |end| &command[..end],
        )
}

/// Windows does not care how a path is written.
pub fn is_same_program(one: &Path, other: &Path) -> bool {
    let plain = |path: &Path| {
        let path = path.to_string_lossy().replace('/', r"\").to_lowercase();
        path.strip_prefix(r"\\?\")
            .map_or(path.clone(), str::to_owned)
    };
    plain(one) == plain(other)
}

pub fn starts(command: &str, own: &Path) -> bool {
    program(command).is_some_and(|program| is_same_program(&program, own))
}

/// What becomes of a scheme, going by the command that has it now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Claim {
    /// It is ours, and as it would be written now.
    Keep,
    Write,
    /// Another program has it.
    Leave,
}

pub fn claim(now: Option<&str>, own: &Path, is_there: impl Fn(&Path) -> bool) -> Claim {
    let Some(command) = now else {
        return Claim::Write;
    };
    match program(command) {
        _ if command == for_links(own) => Claim::Keep,
        Some(other) if !is_same_program(&other, own) && is_there(&other) => Claim::Leave,
        _ => Claim::Write,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const OWN: &str = r"C:\Program Files\Myntra Concord\Myntra Concord.exe";

    #[test]
    fn what_is_written_names_the_program_it_reads_back_as() {
        for path in [OWN, r"D:\软件 $x\100% 好\myntra.exe", r"C:\a.exe b\c.exe"] {
            let path = Path::new(path);
            assert_eq!(program(&at_login(path)).unwrap(), path);
            assert_eq!(program(&for_links(path)).unwrap(), path);
        }
        assert_eq!(
            at_login(Path::new(OWN)),
            r#""C:\Program Files\Myntra Concord\Myntra Concord.exe" --started-at-login"#
        );
    }

    #[test]
    fn a_path_without_quotes_is_found_whole() {
        assert_eq!(program(OWN).unwrap(), Path::new(OWN));
        let shouted = OWN.replace(".exe", ".EXE");
        assert_eq!(
            program(&format!("{shouted} --hidden %1")).unwrap(),
            Path::new(&shouted)
        );
        assert_eq!(program("tool %1").unwrap(), Path::new("tool"));
        assert_eq!(program("  "), None);
        assert_eq!(program(r#""""#), None);
    }

    #[test]
    fn the_same_path_may_be_written_in_many_ways() {
        let own = Path::new(OWN);
        for other in [
            r"c:\program files\MYNTRA concord\myntra concord.exe",
            "C:/Program Files/Myntra Concord/Myntra Concord.exe",
            r"\\?\C:\Program Files\Myntra Concord\Myntra Concord.exe",
        ] {
            assert!(is_same_program(own, Path::new(other)), "{other}");
        }
        assert!(!is_same_program(own, Path::new(r"C:\Myntra Concord.exe")));
    }

    #[test]
    fn only_what_starts_this_very_program_is_taken_along() {
        let own = Path::new(OWN);
        for command in [&at_login(own), &for_links(own), OWN] {
            assert!(starts(command, own), "{command}");
        }
        for other in [
            "",
            r#""C:\Myntra Concord.exe" "%1""#,
            r#""C:\Other\other.exe""#,
        ] {
            assert!(!starts(other, own), "{other}");
        }
    }

    #[test]
    fn a_scheme_is_taken_from_nobody_who_is_still_there() {
        let own = Path::new(OWN);
        let other = r#""C:\Other\other.exe" "%1""#;
        let everything = |_: &Path| true;
        let nothing = |_: &Path| false;
        assert_eq!(claim(None, own, everything), Claim::Write);
        assert_eq!(claim(Some(&for_links(own)), own, everything), Claim::Keep);
        assert_eq!(claim(Some(other), own, everything), Claim::Leave);
        assert_eq!(claim(Some(other), own, nothing), Claim::Write);
        assert_eq!(claim(Some(""), own, everything), Claim::Write);
        // An older version of this same program, without the quotes.
        assert_eq!(
            claim(Some(&format!("{OWN} %1")), own, everything),
            Claim::Write
        );
    }
}
