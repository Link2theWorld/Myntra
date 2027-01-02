//! The two desktop files Myntra writes for the user, and what there is to read in one.

use super::start::AT_LOGIN;
use crate::base::edition::Edition;

const GROUP: &str = "[Desktop Entry]";

/// `TryExec` makes the desktop pass over a file whose program is gone.
pub fn at_login(edition: &Edition, program: &str) -> String {
    entry(&[
        ("Type", "Application"),
        ("Name", &text(edition.display_name)),
        (
            "Comment",
            &text(&format!("Start {} at login", edition.display_name)),
        ),
        ("Exec", &text(&format!("{} {AT_LOGIN}", command(program)))),
        ("TryExec", &text(program)),
        ("Icon", edition.linux_app),
        ("StartupNotify", "false"),
        ("Terminal", "false"),
    ])
}

pub fn for_links(edition: &Edition, program: &str) -> String {
    let schemes: String = edition
        .schemes
        .iter()
        .map(|scheme| format!("{};", mime_type(scheme)))
        .collect();
    entry(&[
        ("Type", "Application"),
        ("Name", &text(edition.display_name)),
        ("Exec", &text(&format!("{} %u", command(program)))),
        ("TryExec", &text(program)),
        ("Icon", edition.linux_app),
        ("NoDisplay", "true"),
        ("StartupNotify", "true"),
        ("MimeType", &schemes),
    ])
}

pub fn mime_type(scheme: &str) -> String {
    format!("x-scheme-handler/{scheme}")
}

fn entry(lines: &[(&str, &str)]) -> String {
    let lines: String = lines
        .iter()
        .map(|(key, value)| format!("{key}={value}\n"))
        .collect();
    format!("{GROUP}\n{lines}")
}

/// GLib and systemd look for a program with `%%` in its name when the path has a percent
/// sign, and read it as they should only behind the first word.
fn command(program: &str) -> String {
    let before = if program.contains('%') { "env " } else { "" };
    format!("{before}{}", argument(program))
}

/// One argument of `Exec`, before it is written down with [`text`]: in quotes, with a
/// backslash before what a quoted one reads, and a percent sign that is no field.
fn argument(argument: &str) -> String {
    let inside: String = argument
        .chars()
        .flat_map(|char| match char {
            '"' | '`' | '$' | '\\' => vec!['\\', char],
            '%' => vec!['%', '%'],
            _ => vec![char],
        })
        .collect();
    format!("\"{inside}\"")
}

/// Every value is read for backslashes first, whatever it means then.
fn text(value: &str) -> String {
    let value = value
        .replace('\\', r"\\")
        .replace('\n', r"\n")
        .replace('\t', r"\t")
        .replace('\r', r"\r");
    match value.strip_prefix(' ') {
        Some(rest) => format!(r"\s{rest}"),
        None => value,
    }
}

/// The user, or a tool that does it for them, turned the start at login off in the
/// file itself.
pub fn is_turned_off(file: &str) -> bool {
    value(file, "Hidden").is_some_and(|hidden| hidden.eq_ignore_ascii_case("true"))
        || value(file, "X-GNOME-Autostart-enabled")
            .is_some_and(|enabled| enabled.eq_ignore_ascii_case("false"))
}

/// The same program started the same way. What the user has added is theirs.
pub fn starts_the_same(file: &str, wanted: &str) -> bool {
    ["Exec", "TryExec"]
        .iter()
        .all(|key| value(file, key) == value(wanted, key))
}

fn value<'a>(file: &'a str, key: &str) -> Option<&'a str> {
    file.lines()
        .map(str::trim)
        .skip_while(|line| *line != GROUP)
        .skip(1)
        .take_while(|line| !line.starts_with('['))
        .find_map(|line| {
            let (name, value) = line.split_once('=')?;
            (name.trim_end() == key).then(|| value.trim_start())
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::base::edition::CONCORD;

    /// As a version before this one wrote it.
    const OLDER: &str = "[Desktop Entry]\n\
        Type=Application\n\
        Name=Myntra Concord\n\
        Comment=Myntra Concord startup script\n\
        Exec=/usr/libexec/myntra-concord/Myntra\n\
        StartupNotify=false\n\
        Terminal=false";

    #[test]
    fn a_path_is_written_so_that_every_character_survives() {
        let file = at_login(&CONCORD, r#"/opt/我的 $app/100%/a"b`c\d"#);
        assert!(
            file.contains(r#"Exec=env "/opt/我的 \\$app/100%%/a\\"b\\`c\\\\d" --started-at-login"#)
        );
        assert!(file.contains(r#"TryExec=/opt/我的 $app/100%/a"b`c\\d"#));
        assert!(at_login(&CONCORD, "/opt/m").contains("\nExec=\"/opt/m\" --started-at-login\n"));
    }

    #[test]
    fn the_file_for_links_claims_every_scheme_and_stays_out_of_sight() {
        let file = for_links(&CONCORD, "/opt/m");
        assert!(file.starts_with("[Desktop Entry]\nType=Application\n"));
        assert!(file.contains("\nExec=\"/opt/m\" %u\n"));
        assert!(for_links(&CONCORD, "/opt/5%").contains("\nExec=env \"/opt/5%%\" %u\n"));
        assert!(file.contains("\nNoDisplay=true\n"));
        assert!(file.ends_with("\nMimeType=x-scheme-handler/myntra-concord;\n"));
    }

    #[test]
    fn an_older_file_is_on_and_needs_writing_again() {
        let wanted = at_login(&CONCORD, "/usr/libexec/myntra-concord/Myntra");
        assert!(!is_turned_off(OLDER));
        assert!(!starts_the_same(OLDER, &wanted));
        assert!(starts_the_same(&wanted, &wanted));
    }

    #[test]
    fn what_the_user_added_is_no_reason_to_write_it_again() {
        let wanted = at_login(&CONCORD, "/opt/m");
        let added = wanted.replace(
            "Terminal=false",
            "Terminal=false\nX-GNOME-Autostart-Delay=9",
        );
        assert!(starts_the_same(&added, &wanted));
        assert!(!starts_the_same(
            &wanted.replace("/opt/m", "/opt/n"),
            &wanted
        ));
    }

    #[test]
    fn both_ways_to_turn_it_off_are_known() {
        for line in [
            "Hidden=true",
            "Hidden = True",
            "X-GNOME-Autostart-enabled=false",
        ] {
            assert!(is_turned_off(&format!("{OLDER}\n{line}")), "{line}");
        }
        for line in [
            "Hidden=false",
            "#Hidden=true",
            "X-GNOME-Autostart-enabled=true",
            "[Desktop Action quit]\nHidden=true",
        ] {
            assert!(!is_turned_off(&format!("{OLDER}\n{line}")), "{line}");
        }
        assert!(!is_turned_off("Hidden=true"));
        assert!(!is_turned_off(""));
    }
}
