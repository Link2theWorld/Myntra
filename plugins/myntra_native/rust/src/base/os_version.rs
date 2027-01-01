use std::sync::OnceLock;

/// Ordered, so `current() >= OsVersion::new(10, 0, 22000)` tells Windows 11.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub struct OsVersion {
    pub major: u32,
    pub minor: u32,
    pub build: u32,
}

impl OsVersion {
    pub const fn new(major: u32, minor: u32, build: u32) -> Self {
        Self {
            major,
            minor,
            build,
        }
    }
}

/// On Linux it is the distribution's own version. All zero where it cannot be read.
pub fn current() -> OsVersion {
    static VERSION: OnceLock<OsVersion> = OnceLock::new();
    *VERSION.get_or_init(read)
}

#[cfg(windows)]
fn read() -> OsVersion {
    use windows_sys::Wdk::System::SystemServices::RtlGetVersion;
    use windows_sys::Win32::System::SystemInformation::OSVERSIONINFOW;

    let mut info = OSVERSIONINFOW {
        dwOSVersionInfoSize: size_of::<OSVERSIONINFOW>() as u32,
        ..Default::default()
    };
    // SAFETY: the structure says its own size, and outlives the call.
    if unsafe { RtlGetVersion(&mut info) } != 0 {
        return OsVersion::default();
    }
    OsVersion::new(info.dwMajorVersion, info.dwMinorVersion, info.dwBuildNumber)
}

#[cfg(target_os = "macos")]
fn read() -> OsVersion {
    let version = objc2_foundation::NSProcessInfo::processInfo().operatingSystemVersion();
    let part = |value: isize| u32::try_from(value).unwrap_or_default();
    OsVersion::new(
        part(version.majorVersion),
        part(version.minorVersion),
        part(version.patchVersion),
    )
}

#[cfg(target_os = "linux")]
fn read() -> OsVersion {
    ["/etc/os-release", "/usr/lib/os-release"]
        .iter()
        .find_map(|path| std::fs::read_to_string(path).ok())
        .map(|release| parse_os_release(&release))
        .unwrap_or_default()
}

#[cfg(any(target_os = "linux", test))]
fn parse_os_release(release: &str) -> OsVersion {
    let id = release
        .lines()
        .find_map(|line| line.strip_prefix("VERSION_ID="))
        .unwrap_or_default();
    let mut parts = id
        .trim()
        .trim_matches(['"', '\''])
        .split('.')
        .map(|part| part.parse().unwrap_or_default());
    OsVersion::new(
        parts.next().unwrap_or_default(),
        parts.next().unwrap_or_default(),
        parts.next().unwrap_or_default(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn this_computer_has_a_version() {
        assert!(current() > OsVersion::default());
        #[cfg(target_os = "macos")]
        assert!(current() >= OsVersion::new(12, 0, 0));
        #[cfg(windows)]
        assert!(current() >= OsVersion::new(10, 0, 17763));
    }

    #[test]
    fn a_distribution_says_its_version_in_os_release() {
        let ubuntu = "NAME=\"Ubuntu\"\nVERSION_ID=\"26.04\"\n";
        assert_eq!(parse_os_release(ubuntu), OsVersion::new(26, 4, 0));
        assert_eq!(
            parse_os_release("VERSION_ID=13\n"),
            OsVersion::new(13, 0, 0)
        );
        assert_eq!(parse_os_release("ID=arch\n"), OsVersion::default());
    }
}
