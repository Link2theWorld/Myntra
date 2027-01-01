use x11rb::connection::Connection;
use x11rb::errors::ReplyError;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt, MapState, Window};
use x11rb::rust_connection::RustConnection;

use super::Seen;

/// From the desktop on Wayland, where nobody else sees the windows of a program.
pub fn windows_of(pid: u32) -> Vec<Seen> {
    super::wayland::windows_of(pid).unwrap_or_else(|| on_x11(pid))
}

fn on_x11(pid: u32) -> Vec<Seen> {
    let Ok((connection, screen)) = x11rb::connect(None) else {
        return Vec::new();
    };
    let root = connection.setup().roots[screen].root;
    let mut seen = Vec::new();
    let mut waiting = vec![root];
    while let Some(window) = waiting.pop() {
        if let Ok(Some(found)) = look(&connection, root, window, pid) {
            seen.push(found);
        }
        if let Ok(Ok(tree)) = connection.query_tree(window).map(|tree| tree.reply()) {
            waiting.extend(tree.children);
        }
    }
    seen
}

fn look(
    connection: &RustConnection,
    root: Window,
    window: Window,
    pid: u32,
) -> Result<Option<Seen>, ReplyError> {
    let owner = connection.intern_atom(false, b"_NET_WM_PID")?.reply()?.atom;
    let owner = connection
        .get_property(false, window, owner, AtomEnum::CARDINAL, 0, 1)?
        .reply()?;
    let is_ours = owner.value32().and_then(|mut values| values.next()) == Some(pid);
    if !is_ours
        || connection.get_window_attributes(window)?.reply()?.map_state != MapState::VIEWABLE
    {
        return Ok(None);
    }
    let size = connection.get_geometry(window)?.reply()?;
    let place = connection
        .translate_coordinates(window, root, 0, 0)?
        .reply()?;
    let title = connection
        .get_property(false, window, AtomEnum::WM_NAME, AtomEnum::ANY, 0, 64)?
        .reply()?;
    Ok(Some(Seen {
        title: String::from_utf8_lossy(&title.value).into_owned(),
        left: place.dst_x.into(),
        top: place.dst_y.into(),
        width: size.width.into(),
        height: size.height.into(),
    }))
}
