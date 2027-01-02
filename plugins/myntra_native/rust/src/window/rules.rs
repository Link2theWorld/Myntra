//! Where the window goes and what a press on it means, decided from numbers alone.
//! Lengths are in the units of the system: pixels of the screen on Windows, logical
//! ones on a Mac and on Linux, where `units` is always 1.

use crate::api::window::{Area, Placement, TitleBar};

pub const DEFAULT_SIZE: Size = Size::new(900.0, 640.0);
pub const FAILURE_SIZE: Size = Size::new(680.0, 580.0);
pub const SMALLEST: Size = Size::new(380.0, 400.0);

/// How much of a display a window takes that nobody has sized yet.
const FIRST_SHARE: f64 = 0.9;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Size {
    pub width: f64,
    pub height: f64,
}

impl Size {
    pub const fn new(width: f64, height: f64) -> Self {
        Self { width, height }
    }

    fn times(self, factor: f64) -> Self {
        Self::new(self.width * factor, self.height * factor)
    }

    fn at_most(self, limit: Self) -> Self {
        Self::new(self.width.min(limit.width), self.height.min(limit.height))
    }

    fn at_least(self, limit: Self) -> Self {
        Self::new(self.width.max(limit.width), self.height.max(limit.height))
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub left: f64,
    pub top: f64,
    pub width: f64,
    pub height: f64,
}

impl Frame {
    pub const fn new(left: f64, top: f64, width: f64, height: f64) -> Self {
        Self {
            left,
            top,
            width,
            height,
        }
    }

    pub const fn size(&self) -> Size {
        Size::new(self.width, self.height)
    }

    /// Nobody would call these two different, and a system rounds.
    pub fn is_near(&self, other: &Self) -> bool {
        let gaps = [
            self.left - other.left,
            self.top - other.top,
            self.width - other.width,
            self.height - other.height,
        ];
        gaps.iter().all(|gap| gap.abs() < 1.0)
    }

    pub fn contains(&self, point: Point) -> bool {
        (self.left..self.left + self.width).contains(&point.x)
            && (self.top..self.top + self.height).contains(&point.y)
    }

    fn shared_with(&self, other: &Self) -> Size {
        let width =
            (self.left + self.width).min(other.left + other.width) - self.left.max(other.left);
        let height =
            (self.top + self.height).min(other.top + other.height) - self.top.max(other.top);
        Size::new(width.max(0.0), height.max(0.0))
    }

    fn strip(&self, height: f64) -> Self {
        Self { height, ..*self }
    }

    fn centered_in(size: Size, area: &Self) -> Self {
        Self::new(
            (area.left + (area.width - size.width) / 2.0).round(),
            (area.top + (area.height - size.height) / 2.0).round(),
            size.width,
            size.height,
        )
    }

    /// As the interface counts, from the units of the system.
    pub fn to_area(self, units: f64) -> Area {
        Area {
            left: self.left / units,
            top: self.top / units,
            width: self.width / units,
            height: self.height / units,
        }
    }
}

impl From<Area> for Frame {
    fn from(area: Area) -> Self {
        Self::new(area.left, area.top, area.width, area.height)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Display {
    pub area: Frame,
    pub work_area: Frame,
    /// Units of the system in a logical pixel.
    pub units: f64,
    pub scale: f64,
    pub is_main: bool,
}

/// The size in logical pixels and the place in units of the system, so that a window
/// looks as big as before on a display with another scale and is still where it was.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Wish {
    size: Size,
    place: Option<Point>,
    share: f64,
}

impl Wish {
    pub const fn first(size: Size) -> Self {
        Self {
            size,
            place: None,
            share: FIRST_SHARE,
        }
    }

    /// `None` for a record without a usable size. `has_scale` where a place is divided by
    /// the scale the window had when it was saved; an old record does not say which one
    /// that was, and then it is `units`, those of the window now.
    pub fn saved(placement: &Placement, units: f64, has_scale: bool) -> Option<Self> {
        let size = Size::new(placement.width, placement.height);
        let is_length = |length: f64| length.is_finite() && length > 0.0;
        if !is_length(size.width) || !is_length(size.height) {
            return None;
        }
        let factor = if has_scale {
            placement
                .scale
                .filter(|&scale| is_length(scale))
                .unwrap_or(units)
        } else {
            1.0
        };
        let place = placement
            .left
            .zip(placement.top)
            .filter(|(left, top)| left.is_finite() && top.is_finite())
            .map(|(left, top)| Point {
                x: (left * factor).round(),
                y: (top * factor).round(),
            });
        Some(Self {
            size,
            place,
            share: 1.0,
        })
    }

    pub fn of(frame: &Frame, units: f64) -> Self {
        Self {
            size: frame.size().times(1.0 / units),
            place: Some(Point {
                x: frame.left,
                y: frame.top,
            }),
            share: 1.0,
        }
    }

    fn size_on(&self, display: &Display) -> Size {
        let wanted = self.size.at_least(SMALLEST).times(display.units);
        let size = wanted.at_most(display.work_area.size().times(self.share));
        Size::new(size.width.round(), size.height.round())
    }
}

/// Where it goes, and in the middle of the display with the pointer when its title bar
/// would be out of reach where it was. `title` is the logical height of that bar.
/// `None` only without any display.
pub fn place(
    wish: &Wish,
    displays: &[Display],
    pointer: Option<Point>,
    title: f64,
) -> Option<Frame> {
    if let Some(frame) = put_back(wish, displays, title) {
        return Some(frame);
    }
    let home = pointer
        .and_then(|point| displays.iter().find(|display| display.area.contains(point)))
        .or_else(|| displays.iter().find(|display| display.is_main))
        .or_else(|| displays.first())?;
    Some(Frame::centered_in(wish.size_on(home), &home.work_area))
}

fn put_back(wish: &Wish, displays: &[Display], title: f64) -> Option<Frame> {
    let place = wish.place?;
    let on = |display: &Display| {
        let size = wish.size_on(display);
        Frame::new(place.x, place.y, size.width, size.height)
    };
    let seen = |display: &Display| {
        let bar = on(display).strip(title * display.units);
        let shared = bar.shared_with(&display.work_area);
        shared.width * shared.height
    };
    let display = displays
        .iter()
        .max_by(|one, other| seen(one).total_cmp(&seen(other)))?;
    let frame = on(display);
    if !is_in_reach(&frame, displays, title * display.units) {
        return None;
    }
    let size = wish.size.times(display.units);
    let room = &display.work_area;
    // One that had to shrink fills the display, and would hang over its edge.
    Some(Frame {
        left: if size.width > room.width {
            room.left
        } else {
            frame.left
        },
        top: if size.height > room.height {
            room.top
        } else {
            frame.top
        },
        ..frame
    })
}

/// The whole height of the title bar is there, over at least half of its width.
fn is_in_reach(frame: &Frame, displays: &[Display], title: f64) -> bool {
    let bar = frame.strip(title);
    let width: f64 = displays
        .iter()
        .map(|display| bar.shared_with(&display.work_area))
        .filter(|shared| shared.height > title - 0.5)
        .map(|shared| shared.width)
        .sum();
    width >= frame.width / 2.0
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Spot {
    /// The interface gets the press.
    Content,
    Bar,
    Maximize,
}

/// What is at a point of the window, in logical pixels from its top left.
pub fn spot(bar: &TitleBar, at: Point) -> Spot {
    let is_in = |area: &Area| Frame::from(*area).contains(at);
    if !(0.0..bar.height).contains(&at.y) || bar.holes.iter().any(is_in) {
        Spot::Content
    } else if bar.maximize_button.as_ref().is_some_and(is_in) {
        Spot::Maximize
    } else {
        Spot::Bar
    }
}

/// Everything that keeps a window on the screen from being seen. No system knows all
/// of them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u8)]
#[allow(dead_code)]
pub enum Dark {
    Locked = 1,
    Asleep = 2,
    OtherUser = 4,
    Saver = 8,
    OldSaver = 16,
}

/// It can be seen again once all of them are over.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Darkness(u8);

impl Darkness {
    #[must_use]
    pub fn with(self, cause: Dark, is_so: bool) -> Self {
        let rest = self.0 & !(cause as u8);
        Self(if is_so { rest | cause as u8 } else { rest })
    }

    pub fn is_dark(self) -> bool {
        self.0 != 0
    }
}

#[cfg(test)]
mod tests;
