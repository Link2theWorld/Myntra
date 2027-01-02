//! Two small lines beside the icon, in one picture with it: where a button puts its
//! text differs from one macOS to the next.

use block2::RcBlock;
use objc2::AllocAnyThread;
use objc2::rc::Retained;
use objc2::runtime::{AnyObject, Bool};
use objc2_app_kit::{
    NSAttributedStringNSStringDrawing, NSColor, NSFont, NSFontAttributeName, NSFontWeightRegular,
    NSForegroundColorAttributeName, NSImage,
};
use objc2_foundation::{NSAttributedString, NSDictionary, NSPoint, NSRect, NSSize, NSString};

use super::ICON;
use crate::api::tray::TraySpeed;

const FONT: f64 = 8.75;
const LINE: f64 = ICON / 2.0;
const GAP: f64 = 5.0;

/// As `lib/desktop/tray/speed.dart` writes them, one for each length and unit.
const WIDEST: [&str; 9] = [
    "999 B/s",
    "99.9 KB/s",
    "99.9 MB/s",
    "99.9 GB/s",
    "99.9 TB/s",
    "999 KB/s",
    "999 MB/s",
    "999 GB/s",
    "999 TB/s",
];

fn width() -> f64 {
    thread_local! {
        static WIDTH: f64 = GAP + WIDEST
            .iter()
            .map(|text| styled(text, &NSColor::blackColor()).size().width)
            .fold(0.0, f64::max)
            .ceil();
    }
    WIDTH.with(|width| *width)
}

/// Drawn anew for each menu bar. A template gets its color from that, and the text
/// beside a colored icon looks for its own.
pub fn beside(icon: &Retained<NSImage>, speed: &TraySpeed) -> Retained<NSImage> {
    let is_template = icon.isTemplate();
    let color = if is_template {
        NSColor::blackColor()
    } else {
        NSColor::labelColor()
    };
    let lines = [(&speed.up, LINE), (&speed.down, 0.0)].map(|(text, bottom)| {
        let text = styled(text, &color);
        let baseline = (bottom + (LINE - font().capHeight()) / 2.0).round();
        let left = ICON + width() - text.size().width;
        (text, NSPoint::new(left, baseline + font().descender()))
    });
    let icon = icon.clone();
    let draw = RcBlock::new(move |_: NSRect| {
        icon.drawInRect(NSRect::new(NSPoint::ZERO, icon.size()));
        for (text, at) in &lines {
            text.drawAtPoint(*at);
        }
        Bool::YES
    });
    let size = NSSize::new(ICON + width(), ICON);
    let image = NSImage::imageWithSize_flipped_drawingHandler(size, false, &draw);
    image.setTemplate(is_template);
    image
}

fn font() -> Retained<NSFont> {
    // SAFETY: a constant that AppKit sets before any code runs.
    NSFont::monospacedDigitSystemFontOfSize_weight(FONT, unsafe { NSFontWeightRegular })
}

fn styled(text: &str, color: &NSColor) -> Retained<NSAttributedString> {
    let font = font();
    // SAFETY: constants that AppKit sets before any code runs.
    let names = unsafe { [NSFontAttributeName, NSForegroundColorAttributeName] };
    let values: [&AnyObject; 2] = [font.as_ref(), color.as_ref()];
    let attributes = NSDictionary::from_slices(&names, &values);
    // SAFETY: each name has the kind of value that AppKit documents for it.
    unsafe {
        NSAttributedString::initWithString_attributes(
            NSAttributedString::alloc(),
            &NSString::from_str(text),
            Some(&attributes),
        )
    }
}

#[cfg(test)]
mod tests {
    use objc2_app_kit::{NSBitmapImageRep, NSGraphicsContext};

    use super::*;

    fn texts() -> Vec<String> {
        let mut texts: Vec<_> = (0..1000).map(|number| format!("{number} B/s")).collect();
        for unit in ["KB", "MB", "GB", "TB"] {
            texts.extend(
                (10..1000).map(|tenths| format!("{:.1} {unit}/s", f64::from(tenths) / 10.0)),
            );
            texts.extend((100..1000).map(|number| format!("{number} {unit}/s")));
        }
        texts
    }

    fn width_of(text: &str) -> f64 {
        styled(text, &NSColor::blackColor()).size().width
    }

    #[test]
    fn no_text_is_wider_than_the_room_for_it() {
        let widest = texts()
            .iter()
            .map(|text| width_of(text))
            .fold(0.0, f64::max);
        assert!(GAP + widest <= width(), "{widest}");
        assert!(width() < GAP + widest + 1.0);
    }

    #[test]
    fn a_digit_is_as_wide_as_any_other() {
        for digit in 1..10 {
            assert_eq!(width_of(&digit.to_string()), width_of("0"));
        }
    }

    const SCALE: usize = 4;

    /// Which points of the picture beside an empty icon are drawn, from the top left.
    fn drawn(up: &str, down: &str) -> Vec<Vec<bool>> {
        let icon = NSImage::initWithSize(NSImage::alloc(), NSSize::new(ICON, ICON));
        let speed = TraySpeed {
            up: up.to_owned(),
            down: down.to_owned(),
        };
        let image = beside(&icon, &speed);
        let size = image.size();
        let (wide, high) = (size.width as usize * SCALE, size.height as usize * SCALE);
        // SAFETY: no planes of ours, so the system makes and keeps them.
        let picture = unsafe {
            NSBitmapImageRep::initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel(
                NSBitmapImageRep::alloc(),
                std::ptr::null_mut(),
                wide as isize,
                high as isize,
                8,
                4,
                true,
                false,
                objc2_app_kit::NSDeviceRGBColorSpace,
                0,
                0,
            )
        }
        .expect("a picture");
        picture.setSize(size);
        let context = NSGraphicsContext::graphicsContextWithBitmapImageRep(&picture);
        NSGraphicsContext::saveGraphicsState_class();
        NSGraphicsContext::setCurrentContext(context.as_deref());
        image.drawInRect(NSRect::new(NSPoint::ZERO, size));
        NSGraphicsContext::restoreGraphicsState_class();
        (0..high as isize)
            .map(|y| {
                (0..wide as isize)
                    .map(|x| {
                        let color = picture.colorAtX_y(x, y);
                        color.is_some_and(|color| color.alphaComponent() > 0.5)
                    })
                    .collect()
            })
            .collect()
    }

    #[test]
    fn the_lines_are_even_above_and_below_the_middle() {
        let rows = drawn("88.8 KB", "88.8 KB");
        let is_drawn: Vec<_> = rows.iter().map(|row| row.contains(&true)).collect();
        let above = is_drawn.iter().take_while(|&&drawn| !drawn).count();
        let below = is_drawn.iter().rev().take_while(|&&drawn| !drawn).count();
        assert!(above > 0 && below > 0);
        assert!(above.abs_diff(below) <= SCALE, "{above} {below}");
        let middle = rows.len() / 2;
        assert!(!is_drawn[middle - 1] && !is_drawn[middle]);
    }

    #[test]
    fn another_number_moves_neither_the_picture_nor_the_unit() {
        let first = drawn("0 KB", "0 KB");
        let unit = (ICON + width()) as usize * SCALE - 12 * SCALE;
        for other in ["8.8 KB", "88.8 KB", "888 KB"] {
            let next = drawn(other, other);
            assert_eq!(next[0].len(), first[0].len());
            assert!(
                next.iter()
                    .zip(&first)
                    .all(|(next, first)| next[unit..] == first[unit..])
            );
            assert!(
                next.iter()
                    .all(|row| !row[..ICON as usize * SCALE].contains(&true))
            );
        }
    }
}
