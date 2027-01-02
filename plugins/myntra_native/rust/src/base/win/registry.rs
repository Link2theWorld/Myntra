use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    ERROR_FILE_NOT_FOUND, ERROR_MORE_DATA, ERROR_NO_MORE_ITEMS, ERROR_SUCCESS,
};
use windows_sys::Win32::System::Registry::{
    HKEY, KEY_READ, REG_BINARY, REG_CREATED_NEW_KEY, REG_DWORD, REG_EXPAND_SZ,
    REG_OPTION_NON_VOLATILE, REG_ROUTINE_FLAGS, REG_SZ, RRF_NOEXPAND, RRF_RT_ANY,
    RRF_RT_REG_BINARY, RRF_RT_REG_DWORD, RRF_RT_REG_EXPAND_SZ, RRF_RT_REG_MULTI_SZ, RRF_RT_REG_SZ,
    RegCloseKey, RegCreateKeyExW, RegDeleteTreeW, RegDeleteValueW, RegEnumKeyExW, RegEnumValueW,
    RegGetValueW, RegOpenKeyExW, RegSetValueExW,
};

use super::wide;

/// An open key. Errors are the system's own numbers.
pub struct RegKey(HKEY);

// SAFETY: a key handle belongs to the process, not to the thread that opened it.
unsafe impl Send for RegKey {}

impl RegKey {
    pub fn open(root: HKEY, path: &str) -> Option<Self> {
        Self::open_with(root, path, KEY_READ)
    }

    pub fn open_with(root: HKEY, path: &str, access: u32) -> Option<Self> {
        Self::try_open(root, path, access).ok()
    }

    pub fn try_open(root: HKEY, path: &str, access: u32) -> Result<Self, u32> {
        let path = wide(path);
        let mut key = null_mut();
        // SAFETY: the path is nul-terminated, and both outlive the call.
        let status = unsafe { RegOpenKeyExW(root, path.as_ptr(), 0, access, &mut key) };
        succeeded(status).map(|()| Self(key))
    }

    /// Opens the key, making it and what leads to it where they are missing.
    pub fn create(root: HKEY, path: &str, access: u32) -> Result<Self, u32> {
        let path = wide(path);
        let mut key = null_mut();
        let mut disposition = REG_CREATED_NEW_KEY;
        // SAFETY: the path is nul-terminated, and everything outlives the call.
        let status = unsafe {
            RegCreateKeyExW(
                root,
                path.as_ptr(),
                0,
                null(),
                REG_OPTION_NON_VOLATILE,
                access,
                null(),
                &mut key,
                &mut disposition,
            )
        };
        succeeded(status).map(|()| Self(key))
    }

    /// The value as it lies there, with its type. The size is asked for first, and
    /// again for as long as somebody makes the value longer in between.
    pub fn value(&self, name: &str, accepted: REG_ROUTINE_FLAGS) -> Result<(u32, Vec<u8>), u32> {
        let name = wide(name);
        let mut content = Vec::new();
        loop {
            let mut kind = 0;
            let mut length = content.len() as u32;
            let into: *mut u8 = if content.is_empty() {
                null_mut()
            } else {
                content.as_mut_ptr()
            };
            // SAFETY: `length` is the size of what `into` points to; with a null one the
            // call only says how much there is.
            let status = unsafe {
                RegGetValueW(
                    self.0,
                    null(),
                    name.as_ptr(),
                    accepted,
                    &mut kind,
                    into.cast(),
                    &mut length,
                )
            };
            match status {
                ERROR_SUCCESS if length as usize <= content.len() => {
                    content.truncate(length as usize);
                    return Ok((kind, content));
                }
                ERROR_SUCCESS | ERROR_MORE_DATA => {
                    content.resize((length as usize).max(content.len() + 1), 0);
                }
                _ => return Err(status),
            }
        }
    }

    pub fn write_string(&self, name: &str, text: &str) -> Result<(), u32> {
        let bytes: Vec<u8> = wide(text).into_iter().flat_map(u16::to_le_bytes).collect();
        self.write(name, REG_SZ, &bytes)
    }

    pub fn write_binary(&self, name: &str, bytes: &[u8]) -> Result<(), u32> {
        self.write(name, REG_BINARY, bytes)
    }

    pub fn write_dword(&self, name: &str, value: u32) -> Result<(), u32> {
        self.write(name, REG_DWORD, &value.to_le_bytes())
    }

    fn write(&self, name: &str, kind: u32, bytes: &[u8]) -> Result<(), u32> {
        let name = wide(name);
        // SAFETY: the length is that of `bytes`, and both outlive the call.
        succeeded(unsafe {
            RegSetValueExW(
                self.0,
                name.as_ptr(),
                0,
                kind,
                bytes.as_ptr(),
                bytes.len() as u32,
            )
        })
    }

    /// Gone already counts as deleted.
    pub fn delete_value(&self, name: &str) -> Result<(), u32> {
        let name = wide(name);
        // SAFETY: the name is nul-terminated and outlives the call.
        match unsafe { RegDeleteValueW(self.0, name.as_ptr()) } {
            ERROR_FILE_NOT_FOUND => Ok(()),
            status => succeeded(status),
        }
    }

    /// The key below this one, with everything in it. Gone already counts as deleted.
    pub fn delete_tree(&self, path: &str) -> Result<(), u32> {
        let path = wide(path);
        // SAFETY: the path is nul-terminated and outlives the call.
        match unsafe { RegDeleteTreeW(self.0, path.as_ptr()) } {
            ERROR_FILE_NOT_FOUND => Ok(()),
            status => succeeded(status),
        }
    }

    pub fn has_value(&self, name: &str) -> bool {
        let name = wide(name);
        // SAFETY: every other pointer may be null, which asks only whether it is there.
        let status = unsafe {
            RegGetValueW(
                self.0,
                null(),
                name.as_ptr(),
                RRF_RT_ANY | RRF_NOEXPAND,
                null_mut(),
                null_mut(),
                null_mut(),
            )
        };
        status == ERROR_SUCCESS
    }

    fn read(&self, name: &str, accepted: REG_ROUTINE_FLAGS) -> Option<Vec<u8>> {
        self.value(name, accepted).ok().map(|(_, content)| content)
    }

    pub fn dword(&self, name: &str) -> Option<u32> {
        let bytes = self.read(name, RRF_RT_REG_DWORD)?;
        Some(u32::from_le_bytes(bytes.try_into().ok()?))
    }

    pub fn binary(&self, name: &str) -> Option<Vec<u8>> {
        self.read(name, RRF_RT_REG_BINARY)
    }

    pub fn string(&self, name: &str) -> Option<String> {
        let bytes = self.read(name, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND)?;
        decode_utf16_string(&bytes)
    }

    pub fn multi_string(&self, name: &str) -> Option<String> {
        let bytes = self.read(name, RRF_RT_REG_MULTI_SZ)?;
        let units: Vec<u16> = bytes
            .as_chunks::<2>()
            .0
            .iter()
            .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
            .collect();
        let parts: Vec<String> = units
            .split(|&unit| unit == 0)
            .filter(|part| !part.is_empty())
            .map(String::from_utf16_lossy)
            .collect();
        (!parts.is_empty()).then(|| parts.join(";"))
    }

    pub fn has_subkeys(&self) -> bool {
        let mut name = [0u16; 256];
        let mut len = name.len() as u32;
        // SAFETY: each length is that of its buffer, and a null pointer asks for nothing.
        let status = unsafe {
            RegEnumKeyExW(
                self.0,
                0,
                name.as_mut_ptr(),
                &mut len,
                null(),
                null_mut(),
                null_mut(),
                null_mut(),
            )
        };
        status == ERROR_SUCCESS || status == ERROR_MORE_DATA
    }

    pub fn subkeys(&self) -> Vec<String> {
        let mut names = Vec::new();
        let mut name = [0u16; 256];
        for index in 0.. {
            let mut len = name.len() as u32;
            // SAFETY: each length is that of its buffer, and a null pointer asks for nothing.
            let status = unsafe {
                RegEnumKeyExW(
                    self.0,
                    index,
                    name.as_mut_ptr(),
                    &mut len,
                    null(),
                    null_mut(),
                    null_mut(),
                    null_mut(),
                )
            };
            match status {
                ERROR_SUCCESS => names.push(String::from_utf16_lossy(&name[..len as usize])),
                ERROR_MORE_DATA => {}
                _ => break,
            }
        }
        names
    }

    pub fn enum_string_values(&self) -> Vec<(String, String)> {
        let mut result = Vec::new();
        let mut index = 0u32;
        let mut name_buf = vec![0u16; 512];
        let mut data_buf = vec![0u8; 4096];
        loop {
            let mut name_len = name_buf.len() as u32;
            let mut data_len = data_buf.len() as u32;
            let mut value_type = 0u32;
            // SAFETY: each length is that of its buffer, and a null pointer asks for nothing.
            let status = unsafe {
                RegEnumValueW(
                    self.0,
                    index,
                    name_buf.as_mut_ptr(),
                    &mut name_len,
                    null(),
                    &mut value_type,
                    data_buf.as_mut_ptr(),
                    &mut data_len,
                )
            };
            match status {
                ERROR_NO_MORE_ITEMS => break,
                ERROR_MORE_DATA => {
                    if (data_len as usize) > data_buf.len() {
                        data_buf.resize(data_len as usize, 0);
                        continue;
                    }
                    index += 1;
                }
                ERROR_SUCCESS => {
                    index += 1;
                    if value_type == REG_SZ || value_type == REG_EXPAND_SZ {
                        let name = String::from_utf16_lossy(&name_buf[..name_len as usize]);
                        if let Some(value) = decode_utf16_string(&data_buf[..data_len as usize]) {
                            result.push((name, value));
                        }
                    }
                }
                _ => break,
            }
        }
        result
    }
}

impl Drop for RegKey {
    fn drop(&mut self) {
        // SAFETY: opened by this, and closed nowhere else.
        unsafe { RegCloseKey(self.0) };
    }
}

fn succeeded(status: u32) -> Result<(), u32> {
    match status {
        ERROR_SUCCESS => Ok(()),
        status => Err(status),
    }
}

fn decode_utf16_string(bytes: &[u8]) -> Option<String> {
    let units: Vec<u16> = bytes
        .as_chunks::<2>()
        .0
        .iter()
        .map(|pair| u16::from_le_bytes([pair[0], pair[1]]))
        .collect();
    let end = units
        .iter()
        .position(|&unit| unit == 0)
        .unwrap_or(units.len());
    String::from_utf16(&units[..end]).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows_sys::Win32::System::Registry::{HKEY_CURRENT_USER, KEY_ALL_ACCESS};

    /// A key of this test run's own, gone again at the end.
    struct Scratch(String);

    impl Scratch {
        fn new(name: &str) -> (Self, RegKey) {
            let path = format!(r"Software\MyntraNativeTest\{name}-{}", std::process::id());
            let key = RegKey::create(HKEY_CURRENT_USER, &path, KEY_ALL_ACCESS).unwrap();
            (Self(path), key)
        }
    }

    impl Drop for Scratch {
        fn drop(&mut self) {
            if let Ok(root) = RegKey::try_open(HKEY_CURRENT_USER, "", KEY_ALL_ACCESS) {
                let _ = root.delete_tree(&self.0);
            }
        }
    }

    #[test]
    fn what_is_written_reads_back() {
        let (_scratch, key) = Scratch::new("values");
        let long = "长".repeat(3000);
        key.write_string("text", &long).unwrap();
        key.write_string("empty", "").unwrap();
        key.write_dword("number", 0x1234_5678).unwrap();
        key.write_binary("bytes", &[2, 0, 0]).unwrap();

        assert_eq!(key.string("text").unwrap(), long);
        assert_eq!(key.string("empty").unwrap(), "");
        assert_eq!(key.dword("number"), Some(0x1234_5678));
        assert_eq!(key.binary("bytes").unwrap(), [2, 0, 0]);
        assert_eq!(key.value("number", RRF_RT_ANY).unwrap().0, REG_DWORD);
        assert_eq!(key.dword("text"), None);
        assert_eq!(key.value("absent", RRF_RT_ANY), Err(ERROR_FILE_NOT_FOUND));
        assert_eq!(key.enum_string_values().len(), 2);
    }

    #[test]
    fn an_empty_binary_value_is_a_value() {
        let (_scratch, key) = Scratch::new("empty");
        key.write_binary("nothing", &[]).unwrap();
        assert!(key.binary("nothing").unwrap().is_empty());
    }

    #[test]
    fn deleting_what_is_not_there_succeeds() {
        let (_scratch, key) = Scratch::new("delete");
        key.write_dword("number", 1).unwrap();
        key.delete_value("number").unwrap();
        key.delete_value("number").unwrap();
        key.delete_tree("below").unwrap();
        assert_eq!(key.dword("number"), None);
    }
}
