use std::path::{Path, PathBuf};

/// The app a program on a Mac belongs to. A browser keeps its helpers several
/// apps deep, and the browser is what the user knows.
pub fn outermost_app(program: &Path) -> Option<PathBuf> {
    outermost_app_where(program, Path::is_dir)
}

fn outermost_app_where(program: &Path, is_dir: impl Fn(&Path) -> bool) -> Option<PathBuf> {
    let mut app = PathBuf::new();
    for part in program.components() {
        app.push(part);
        let is_app = Path::new(part.as_os_str())
            .extension()
            .is_some_and(|extension| extension.eq_ignore_ascii_case("app"));
        if is_app && is_dir(&app) {
            return Some(app);
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn outermost(program: &str) -> Option<PathBuf> {
        outermost_app_where(Path::new(program), |path| {
            path.extension().is_some() && !path.ends_with("missing.app")
        })
    }

    #[test]
    fn the_outermost_app_is_the_one() {
        let helper = "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/h";
        assert_eq!(
            outermost(helper).unwrap(),
            Path::new("/Applications/Browser.app")
        );
        assert_eq!(
            outermost("/Apps/Old.APP/Contents/MacOS/o").unwrap(),
            Path::new("/Apps/Old.APP")
        );
    }

    #[test]
    fn only_a_folder_that_ends_in_app_is_one() {
        assert_eq!(outermost("/usr/local/bin/app"), None);
        assert_eq!(outermost("/opt/myapp/bin/run"), None);
        assert_eq!(outermost("/opt/thing.apple/run"), None);
        assert_eq!(outermost("/Volumes/missing.app/run"), None);
    }
}
