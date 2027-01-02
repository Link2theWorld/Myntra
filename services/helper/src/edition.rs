//! What tells the two editions apart. `build.rs` picks one by the Core's name.

#[cfg(not(concord_edition))]
mod names {
    pub const RECORDED_CORE: &str = env!("CORE_NAME");
    #[cfg(windows)]
    pub const CORE_LIBRARIES: [&str; 0] = [];
    pub const SERVICE_NAME: &str = "MyntraHelperService";
    #[cfg(any(windows, test))]
    pub const WINDOWS_PIPE_NAME: &str = r"\\.\pipe\MyntraHelperService";
    /// `executable_name` in windows/packaging/exe/make_config.yaml.
    #[cfg(any(windows, test))]
    pub const APP_EXECUTABLE: &str = "Myntra.exe";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SERVICE_NAME: &str = "flclash-helper";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_UNIT_PATH: &str = "/etc/systemd/system/flclash-helper.service";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_RUNTIME_DIR_NAME: &str = "flclash";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SOCKET_PATH: &str = "/run/flclash/helper.sock";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_OWNER_UID_ENV: &str = "FLCLASH_HELPER_OWNER_UID";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_OWNER_GID_ENV: &str = "FLCLASH_HELPER_OWNER_GID";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SOCKET_MODE: u32 = 0o600;
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_APP_EXECUTABLES: [&str; 1] = ["FlClash"];
}

#[cfg(concord_edition)]
mod names {
    /// The link by which 5.2.0 and the standard edition know this one's block.
    pub const RECORDED_CORE: &str = "concord";
    #[cfg(windows)]
    pub const CORE_LIBRARIES: [&str; 1] = ["wintun.dll"];
    pub const SERVICE_NAME: &str = "MyntraConcordHelper";
    #[cfg(any(windows, test))]
    pub const WINDOWS_PIPE_NAME: &str = r"\\.\pipe\MyntraConcordHelper";
    #[cfg(any(windows, test))]
    pub const APP_EXECUTABLE: &str = "Myntra Concord.exe";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SERVICE_NAME: &str = "myntra-concord-helper";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_UNIT_PATH: &str = "/etc/systemd/system/myntra-concord-helper.service";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_RUNTIME_DIR_NAME: &str = "myntra-concord";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_STATE_DIR_NAME: &str = "myntra-concord";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SOCKET_PATH: &str = "/run/myntra-concord/helper.sock";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_OWNER_UID_ENV: &str = "MYNTRA_CONCORD_HELPER_OWNER_UID";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_OWNER_GID_ENV: &str = "MYNTRA_CONCORD_HELPER_OWNER_GID";
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_SOCKET_MODE: u32 = 0o600;
    #[cfg(any(target_os = "linux", test))]
    pub const LINUX_APP_EXECUTABLES: [&str; 2] = ["myntra-concord", "FlClash"];
}

pub use names::*;

#[cfg(any(target_os = "linux", target_os = "macos", test))]
pub fn is_own_core(core: &std::path::Path) -> bool {
    core.file_name()
        .is_some_and(|name| name == env!("CORE_NAME") || name == RECORDED_CORE)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    #[test]
    fn a_block_is_this_editions_by_the_name_of_its_core() {
        assert!(is_own_core(&Path::new("/app").join(env!("CORE_NAME"))));
        assert_eq!(
            is_own_core(Path::new("/app/concord")),
            cfg!(concord_edition)
        );
        assert_eq!(
            is_own_core(Path::new("/app/MyntraCore")),
            env!("CORE_NAME") == "MyntraCore"
        );
        assert!(!is_own_core(Path::new("/opt/FlClash/other-core")));
        assert!(!is_own_core(Path::new("/")));
    }

    #[cfg(not(concord_edition))]
    #[test]
    fn standard_edition_keeps_legacy_linux_names() {
        assert_eq!(SERVICE_NAME, "MyntraHelperService");
        assert_eq!(WINDOWS_PIPE_NAME, r"\\.\pipe\MyntraHelperService");
        assert_eq!(LINUX_SERVICE_NAME, "flclash-helper");
        assert_eq!(
            LINUX_UNIT_PATH,
            "/etc/systemd/system/flclash-helper.service"
        );
        assert_eq!(LINUX_RUNTIME_DIR_NAME, "flclash");
        assert_eq!(LINUX_SOCKET_PATH, "/run/flclash/helper.sock");
        assert_eq!(LINUX_OWNER_UID_ENV, "FLCLASH_HELPER_OWNER_UID");
        assert_eq!(LINUX_OWNER_GID_ENV, "FLCLASH_HELPER_OWNER_GID");
        assert_eq!(LINUX_SOCKET_MODE, 0o600);
        assert_eq!(LINUX_APP_EXECUTABLES, ["FlClash"]);
    }

    #[cfg(concord_edition)]
    #[test]
    fn concord_edition_uses_isolated_linux_names() {
        assert_eq!(SERVICE_NAME, "MyntraConcordHelper");
        assert_eq!(WINDOWS_PIPE_NAME, r"\\.\pipe\MyntraConcordHelper");
        assert_eq!(LINUX_SERVICE_NAME, "myntra-concord-helper");
        assert_eq!(
            LINUX_UNIT_PATH,
            "/etc/systemd/system/myntra-concord-helper.service"
        );
        assert_eq!(LINUX_RUNTIME_DIR_NAME, "myntra-concord");
        assert_eq!(LINUX_STATE_DIR_NAME, "myntra-concord");
        assert_eq!(LINUX_SOCKET_PATH, "/run/myntra-concord/helper.sock");
        assert_eq!(LINUX_OWNER_UID_ENV, "MYNTRA_CONCORD_HELPER_OWNER_UID");
        assert_eq!(LINUX_OWNER_GID_ENV, "MYNTRA_CONCORD_HELPER_OWNER_GID");
        assert_eq!(LINUX_SOCKET_MODE, 0o600);
        assert_eq!(LINUX_APP_EXECUTABLES, ["myntra-concord", "FlClash"]);
    }
}
