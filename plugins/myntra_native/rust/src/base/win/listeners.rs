use std::net::{IpAddr, Ipv4Addr, Ipv6Addr};

use windows_sys::Win32::Foundation::{ERROR_INSUFFICIENT_BUFFER, ERROR_NOT_SUPPORTED, NO_ERROR};
use windows_sys::Win32::NetworkManagement::IpHelper::{
    GetExtendedTcpTable, MIB_TCP6ROW_OWNER_PID, MIB_TCPROW_OWNER_PID, TCP_TABLE_OWNER_PID_LISTENER,
};
use windows_sys::Win32::Networking::WinSock::{ADDRESS_FAMILY, AF_INET, AF_INET6};

/// A busy computer opens and closes sockets between the two calls.
const TRIES: usize = 8;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TcpListener {
    pub address: IpAddr,
    pub port: u16,
    pub process: u32,
}

/// Every listening socket, IPv4 first. Fails when either family cannot be read,
/// so that "nobody listens there" is never a guess; a computer without IPv6 has
/// nobody listening on it.
pub fn tcp_listeners() -> Result<Vec<TcpListener>, u32> {
    let mut listeners = rows(AF_INET, |row: &MIB_TCPROW_OWNER_PID| TcpListener {
        address: Ipv4Addr::from(row.dwLocalAddr.to_ne_bytes()).into(),
        port: port(row.dwLocalPort),
        process: row.dwOwningPid,
    })?;
    match rows(AF_INET6, |row: &MIB_TCP6ROW_OWNER_PID| TcpListener {
        address: Ipv6Addr::from(row.ucLocalAddr).into(),
        port: port(row.dwLocalPort),
        process: row.dwOwningPid,
    }) {
        Ok(rows) => listeners.extend(rows),
        Err(ERROR_NOT_SUPPORTED) => {}
        Err(status) => return Err(status),
    }
    Ok(listeners)
}

/// Only the low two bytes count, and they are in network order.
fn port(field: u32) -> u16 {
    let [high, low, ..] = field.to_le_bytes();
    u16::from_be_bytes([high, low])
}

fn rows<Row: Copy>(
    family: ADDRESS_FAMILY,
    convert: impl Fn(&Row) -> TcpListener,
) -> Result<Vec<TcpListener>, u32> {
    let mut memory: Vec<u32> = Vec::new();
    let mut status = ERROR_INSUFFICIENT_BUFFER;
    for _ in 0..TRIES {
        let mut size = (memory.len() * size_of::<u32>()) as u32;
        // SAFETY: `size` is the size of `memory`; with none the call only says how much
        // there is.
        status = unsafe {
            GetExtendedTcpTable(
                memory.as_mut_ptr().cast(),
                &mut size,
                0,
                u32::from(family),
                TCP_TABLE_OWNER_PID_LISTENER,
                0,
            )
        };
        match status {
            NO_ERROR => return Ok(read_table(&memory, convert)),
            ERROR_INSUFFICIENT_BUFFER => {
                memory = vec![0; (size as usize).div_ceil(size_of::<u32>())];
            }
            _ => break,
        }
    }
    Err(status)
}

/// The table is a count and then that many rows, all made of 32-bit fields.
fn read_table<Row: Copy>(
    memory: &[u32],
    convert: impl Fn(&Row) -> TcpListener,
) -> Vec<TcpListener> {
    const { assert!(align_of::<Row>() == align_of::<u32>()) };
    let Some((&count, table)) = memory.split_first() else {
        return Vec::new();
    };
    table
        .chunks_exact(size_of::<Row>() / size_of::<u32>())
        .take(count as usize)
        // SAFETY: a chunk has the size and the alignment of a row, and any bits are valid.
        .map(|row| convert(unsafe { &*row.as_ptr().cast::<Row>() }))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_socket_of_our_own_is_listed_with_this_process() {
        for address in ["127.0.0.1:0", "[::1]:0"] {
            let socket = std::net::TcpListener::bind(address).unwrap();
            let bound = socket.local_addr().unwrap();
            let listed = tcp_listeners().unwrap();
            assert!(
                listed.contains(&TcpListener {
                    address: bound.ip(),
                    port: bound.port(),
                    process: std::process::id(),
                }),
                "{bound} is missing"
            );
        }
    }
}
