use std::mem::zeroed;
use std::ptr::null;

use windows_sys::Win32::Foundation::GetLastError;
use windows_sys::Win32::System::Services::{
    CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceStatusEx, SC_HANDLE,
    SC_MANAGER_CONNECT, SC_STATUS_PROCESS_INFO, SERVICE_QUERY_STATUS, SERVICE_STATUS_PROCESS,
};

use super::wide;

/// Zero while the service has no process.
pub fn service_process_id(name: &str) -> Option<u32> {
    service_status(name).ok().map(|status| status.dwProcessId)
}

/// The error is the system's.
pub fn service_status(name: &str) -> Result<SERVICE_STATUS_PROCESS, u32> {
    // SAFETY: null asks for this computer.
    let scm = unsafe { OpenSCManagerW(null(), null(), SC_MANAGER_CONNECT) };
    if scm.is_null() {
        // SAFETY: has no preconditions.
        return Err(unsafe { GetLastError() });
    }
    let _scm_guard = ServiceHandle(scm);
    let service_name = wide(name);
    // SAFETY: the name is nul-terminated, and the manager is open.
    let service = unsafe { OpenServiceW(scm, service_name.as_ptr(), SERVICE_QUERY_STATUS) };
    if service.is_null() {
        // SAFETY: has no preconditions.
        return Err(unsafe { GetLastError() });
    }
    let _svc_guard = ServiceHandle(service);
    // SAFETY: numbers only, and zero is one.
    let mut status: SERVICE_STATUS_PROCESS = unsafe { zeroed() };
    let mut needed = 0u32;
    // SAFETY: `status` is as long as said, and outlives the call.
    let ok = unsafe {
        QueryServiceStatusEx(
            service,
            SC_STATUS_PROCESS_INFO,
            (&mut status as *mut SERVICE_STATUS_PROCESS).cast::<u8>(),
            size_of::<SERVICE_STATUS_PROCESS>() as u32,
            &mut needed,
        )
    };
    if ok == 0 {
        // SAFETY: has no preconditions.
        return Err(unsafe { GetLastError() });
    }
    Ok(status)
}

struct ServiceHandle(SC_HANDLE);
impl Drop for ServiceHandle {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: opened by this, and closed once.
            unsafe {
                CloseServiceHandle(self.0);
            }
        }
    }
}
