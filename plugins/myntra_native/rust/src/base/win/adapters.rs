use std::marker::PhantomData;

use windows_sys::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, ERROR_NO_DATA, ERROR_SUCCESS};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    GET_ADAPTERS_ADDRESSES_FLAGS, GetAdaptersAddresses, IP_ADAPTER_ADDRESSES_LH,
};
use windows_sys::Win32::Networking::WinSock::AF_UNSPEC;

/// Microsoft suggests starting here, so that one call is enough on most computers.
const FIRST_GUESS: usize = 15 * 1024;
const TRIES: usize = 4;

/// The network adapters at one moment.
pub struct Adapters {
    /// Words, because the list starts with a structure that has to lie on one.
    memory: Vec<u64>,
    is_empty: bool,
}

impl Adapters {
    /// The list can outgrow the size the system asked for between two calls.
    pub fn read(flags: GET_ADAPTERS_ADDRESSES_FLAGS) -> Result<Self, u32> {
        let mut bytes = FIRST_GUESS;
        let mut status = ERROR_BUFFER_OVERFLOW;
        for _ in 0..TRIES {
            let mut memory = vec![0u64; bytes.div_ceil(size_of::<u64>())];
            let mut size = (memory.len() * size_of::<u64>()) as u32;
            // SAFETY: `size` is the size of `memory`, which is aligned for the structure.
            status = unsafe {
                GetAdaptersAddresses(
                    u32::from(AF_UNSPEC),
                    flags,
                    std::ptr::null(),
                    memory.as_mut_ptr().cast(),
                    &mut size,
                )
            };
            match status {
                ERROR_SUCCESS | ERROR_NO_DATA => {
                    return Ok(Self {
                        memory,
                        is_empty: status == ERROR_NO_DATA,
                    });
                }
                ERROR_BUFFER_OVERFLOW => bytes = size as usize,
                _ => break,
            }
        }
        Err(status)
    }

    pub fn iter(&self) -> Iter<'_> {
        Iter {
            next: if self.is_empty {
                std::ptr::null()
            } else {
                self.memory.as_ptr().cast()
            },
            adapters: PhantomData,
        }
    }
}

impl<'a> IntoIterator for &'a Adapters {
    type Item = &'a IP_ADAPTER_ADDRESSES_LH;
    type IntoIter = Iter<'a>;

    fn into_iter(self) -> Iter<'a> {
        self.iter()
    }
}

pub struct Iter<'a> {
    next: *const IP_ADAPTER_ADDRESSES_LH,
    adapters: PhantomData<&'a Adapters>,
}

impl<'a> Iterator for Iter<'a> {
    type Item = &'a IP_ADAPTER_ADDRESSES_LH;

    fn next(&mut self) -> Option<Self::Item> {
        // SAFETY: null, or an entry the system put into memory that lives for `'a`.
        let adapter = unsafe { self.next.as_ref() }?;
        self.next = adapter.Next;
        Some(adapter)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_loopback_adapter_is_always_listed() {
        const IF_TYPE_SOFTWARE_LOOPBACK: u32 = 24;
        let adapters = Adapters::read(0).unwrap();
        assert!(
            adapters
                .iter()
                .any(|adapter| adapter.IfType == IF_TYPE_SOFTWARE_LOOPBACK)
        );
    }
}
