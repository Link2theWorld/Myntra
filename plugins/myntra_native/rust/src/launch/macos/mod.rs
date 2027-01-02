mod events;
mod second;

use std::path::Path;

use objc2::AnyThread;
use objc2::runtime::AnyClass;
use objc2_app_kit::NSWorkspace;
use objc2_foundation::{NSArray, NSBundle, NSString, NSURL};
use objc2_service_management::{SMAppService, SMAppServiceStatus};

use super::autostart::Entry;
use crate::base::main_thread::{self, When};
use crate::base::{Failure, FailureKind, edition};

pub use events::will_launch;

/// macOS 12 has no such class, and no other way that the user could see and undo.
fn is_supported() -> bool {
    AnyClass::get(c"SMAppService").is_some()
}

pub fn entry() -> Result<Entry, Failure> {
    if !is_supported() {
        return Ok(Entry::Unsupported);
    }
    // SAFETY: the class is there, and both calls only ask.
    let status = unsafe { SMAppService::mainAppService().status() };
    Ok(match status {
        SMAppServiceStatus::Enabled => Entry::Current,
        SMAppServiceStatus::RequiresApproval => Entry::Unapproved,
        _ => Entry::Absent,
    })
}

pub fn write_entry(enabled: bool) -> Result<(), Failure> {
    if !is_supported() {
        return Ok(());
    }
    // SAFETY: the class is there, and the service is the program itself.
    let result = unsafe {
        let service = SMAppService::mainAppService();
        if enabled {
            service.registerAndReturnError()
        } else {
            service.unregisterAndReturnError()
        }
    };
    result.map_err(|error| {
        Failure::new(FailureKind::Other, "launch.autostart")
            .with_os_code(i32::try_from(error.code()).unwrap_or_default())
            .with_detail(error.localizedDescription())
    })
}

pub async fn open_autostart_settings() -> Result<(), Failure> {
    if !is_supported() {
        return Err(Failure::unsupported("launch.no-settings"));
    }
    main_thread::call(When::Settled, || {
        // SAFETY: the class is there.
        unsafe { SMAppService::openSystemSettingsLoginItems() };
        Ok(())
    })
    .await
}

/// `Info.plist` claims them. Another program may have them all the same, and another
/// copy of this one is as good.
pub fn register_schemes() -> Result<Vec<String>, Failure> {
    let own = NSBundle::mainBundle().bundleIdentifier();
    let is_ours = |scheme: &&str| {
        let address = NSURL::URLWithString(&NSString::from_str(&format!("{scheme}://")))?;
        let app = NSWorkspace::sharedWorkspace().URLForApplicationToOpenURL(&address)?;
        let app = NSBundle::bundleWithURL(&app)?.bundleIdentifier()?;
        Some(Some(app) == own)
    };
    Ok(edition::chosen()?
        .schemes
        .iter()
        .filter(|scheme| is_ours(scheme).unwrap_or_default())
        .map(|&scheme| scheme.to_owned())
        .collect())
}

pub async fn reveal(path: String) -> Result<(), Failure> {
    main_thread::call(When::Settled, move || {
        let address = NSURL::initFileURLWithPath_isDirectory(
            NSURL::alloc(),
            &NSString::from_str(&path),
            Path::new(&path).is_dir(),
        );
        NSWorkspace::sharedWorkspace()
            .activateFileViewerSelectingURLs(&NSArray::from_retained_slice(&[address]));
        Ok(())
    })
    .await
}
