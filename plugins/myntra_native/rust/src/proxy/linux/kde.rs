//! `kioslaverc`. It is read here, and written by the tool of KDE, which knows how to
//! share the file with the programs that have it open.

use std::io;
use std::path::PathBuf;
use std::time::Duration;

use serde_json::{Value, json};

use super::managed;
use crate::base::{Failure, FailureKind, background, bus, edition};
use crate::proxy::layout::piece::{KDE, KDE_MODE};
use crate::proxy::system::Settings;
use crate::proxy::tool;

pub const FILE: &str = "kioslaverc";
const GROUP: &str = "Proxy Settings";
/// What the tool answers when an administrator has locked the key.
const LOCKED: i32 = 2;

pub fn folder() -> Result<PathBuf, Failure> {
    edition::xdg_dir("XDG_CONFIG_HOME", ".config")
}

pub fn read() -> Result<Settings, Failure> {
    let content = match std::fs::read(folder()?.join(FILE)) {
        Ok(content) => String::from_utf8_lossy(&content).into_owned(),
        Err(error) if error.kind() == io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(Failure::from_io("proxy.kde-file", &error)),
    };
    Ok(settings_in(&content))
}

fn settings_in(content: &str) -> Settings {
    let mut settings: Settings = KDE
        .iter()
        .map(|&name| (name.to_owned(), Value::Null))
        .collect();
    let mut is_ours = false;
    for line in content.lines().map(str::trim) {
        if line.starts_with('[') {
            let group = line.strip_suffix("[$i]").unwrap_or(line);
            is_ours = group == format!("[{GROUP}]");
        } else if is_ours
            && !line.starts_with('#')
            && let Some((key, value)) = line.split_once('=')
        {
            let (name, marks) = key.trim().split_once('[').unwrap_or((key.trim(), ""));
            if let Some(known) = settings.get_mut(name) {
                let is_deleted = marks.starts_with("$d");
                *known = if is_deleted {
                    Value::Null
                } else {
                    json!(unescaped(value.trim()))
                };
            }
        }
    }
    settings
}

fn unescaped(text: &str) -> String {
    let mut plain = String::new();
    let mut signs = text.chars();
    while let Some(sign) = signs.next() {
        if sign != '\\' {
            plain.push(sign);
            continue;
        }
        match signs.next() {
            Some('s') => plain.push(' '),
            Some('t') => plain.push('\t'),
            Some('n') => plain.push('\n'),
            Some('r') => plain.push('\r'),
            Some('x') => {
                let code: String = signs.by_ref().take(2).collect();
                plain.extend(u8::from_str_radix(&code, 16).ok().map(char::from));
            }
            Some(other) => plain.push(other),
            None => {}
        }
    }
    plain
}

pub fn tool() -> Result<PathBuf, Failure> {
    let folders = std::env::var_os("PATH").unwrap_or_default();
    ["kwriteconfig6", "kwriteconfig5"]
        .iter()
        .find_map(|name| {
            std::env::split_paths(&folders)
                .map(|folder| folder.join(name))
                .find(|path| path.is_file())
        })
        .ok_or_else(|| Failure::unsupported("proxy.no-kwriteconfig"))
}

/// What turns it on and off goes last.
pub fn write(now: &Settings, then: &Settings) -> Result<(), Failure> {
    let tool = tool()?;
    let names = KDE.iter().filter(|&&name| name != KDE_MODE);
    for &name in names.chain([&KDE_MODE]) {
        let value = then.get(name).unwrap_or(&Value::Null);
        if value == now.get(name).unwrap_or(&Value::Null) {
            continue;
        }
        let mut arguments = vec!["--file", FILE, "--group", GROUP, "--key", name];
        match value.as_str() {
            Some(text) => arguments.extend(["--", text]),
            None => arguments.push("--delete"),
        }
        let arguments: Vec<_> = arguments.into_iter().map(str::to_owned).collect();
        match tool::run(&tool.to_string_lossy(), &arguments)?.code {
            0 => {}
            LOCKED => return Err(managed().with_os_code(LOCKED)),
            code => {
                return Err(
                    Failure::new(FailureKind::Other, "proxy.kwriteconfig").with_os_code(code)
                );
            }
        }
    }
    Ok(())
}

/// The tool leaves an empty file where there was none.
pub fn remove_if_empty() -> Result<(), Failure> {
    let path = folder()?.join(FILE);
    if std::fs::metadata(&path).is_ok_and(|about| about.len() == 0) {
        std::fs::remove_file(path).map_err(|error| Failure::from_io("proxy.kde-file", &error))?;
    }
    Ok(())
}

/// The programs that are running read it again.
pub fn tell() -> Result<(), Failure> {
    let failed = |error: zbus::Error| {
        Failure::new(FailureKind::Other, "proxy.kde-signal").with_detail(error)
    };
    background::block_on(async {
        let told = tokio::time::timeout(Duration::from_secs(1), async {
            bus::session()
                .await?
                .emit_signal(
                    None::<()>,
                    "/KIO/Scheduler",
                    "org.kde.KIO.Scheduler",
                    "reparseSlaveConfiguration",
                    &"",
                )
                .await
                .map_err(failed)
        });
        told.await
            .unwrap_or_else(|_| Err(Failure::new(FailureKind::TimedOut, "proxy.kde-signal")))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_file_is_read_as_kde_reads_it() {
        let settings = settings_in(
            "[Other]\nProxyType=4\n\n# ProxyType=3\n[Proxy Settings][$i]\n\
             ProxyType[$i]=1\nhttpProxy=http://proxy.example 8080\n\
             NoProxyFor=\\sa\\\\b\\x2c, c\nsocksProxy[$d]\nhttpsProxy[$e]=${HERE}\n\
             Proxy Config Script=\nAuthMode=0\n[Proxy Settings][Nested]\nProxyType=2\n",
        );
        assert_eq!(settings["ProxyType"], "1");
        assert_eq!(settings["httpProxy"], "http://proxy.example 8080");
        assert_eq!(settings["NoProxyFor"], " a\\b,, c");
        assert_eq!(settings["socksProxy"], Value::Null);
        assert_eq!(settings["httpsProxy"], "${HERE}");
        assert_eq!(settings["Proxy Config Script"], "");
        assert_eq!(settings["ReversedException"], Value::Null);
        assert_eq!(settings.len(), KDE.len());
        assert!(settings_in("").values().all(Value::is_null));
    }
}
