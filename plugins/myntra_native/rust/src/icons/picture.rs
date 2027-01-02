use png::{BitDepth, ColorType, Compression, Encoder, SrgbRenderingIntent};
#[cfg(any(windows, target_os = "linux", test))]
use png::{Decoder, DecodingError, Transformations};

use crate::base::{Failure, FailureKind};

/// Square, in sRGB, red first, and without the alpha multiplied into the colours.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picture {
    pub side: u32,
    pub rgba: Vec<u8>,
}

impl Picture {
    #[cfg(any(not(target_os = "linux"), test))]
    pub fn from_premultiplied(side: u32, mut rgba: Vec<u8>) -> Self {
        for [red, green, blue, alpha] in rgba.as_chunks_mut().0 {
            if matches!(alpha, 1..=254) {
                let alpha = u32::from(*alpha);
                for colour in [red, green, blue] {
                    *colour = ((u32::from(*colour) * 255 + alpha / 2) / alpha).min(255) as u8;
                }
            }
        }
        Self { side, rgba }
    }

    /// The Mac does not draw an icon the same to the last bit every time.
    #[cfg(any(target_os = "macos", test))]
    pub fn looks_like(&self, other: &Self) -> bool {
        const UNSEEN: u32 = 3 * 255;
        let pixels = self.rgba.as_chunks().0.iter();
        let mut pairs = pixels.zip(other.rgba.as_chunks().0);
        self.side == other.side
            && pairs.all(|(&one, &two)| {
                let parts = premultiplied(one).into_iter().zip(premultiplied(two));
                parts
                    .into_iter()
                    .all(|(one, two)| one.abs_diff(two) <= UNSEEN)
            })
    }

    pub fn png(&self) -> Result<Vec<u8>, Failure> {
        let mut png = Vec::new();
        let mut encoder = Encoder::new(&mut png, self.side, self.side);
        encoder.set_color(ColorType::Rgba);
        encoder.set_depth(BitDepth::Eight);
        encoder.set_compression(Compression::Balanced);
        encoder.set_source_srgb(SrgbRenderingIntent::Perceptual);
        encoder
            .write_header()
            .and_then(|mut writer| {
                writer.write_image_data(&self.rgba)?;
                writer.finish()
            })
            .map_err(|error| {
                Failure::new(FailureKind::Other, "icons.unwritable").with_detail(error)
            })?;
        Ok(png)
    }
}

/// 255 times as large as a byte would have it.
#[cfg(any(target_os = "macos", test))]
fn premultiplied([red, green, blue, alpha]: [u8; 4]) -> [u32; 4] {
    [red, green, blue, 255].map(|part| u32::from(part) * u32::from(alpha))
}

/// The width and height a PNG file says it has.
#[cfg(any(target_os = "linux", test))]
pub fn png_size(png: &[u8]) -> Option<(u32, u32)> {
    let header = png.strip_prefix(b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR")?;
    let (width, rest) = header.split_first_chunk()?;
    let (height, _) = rest.split_first_chunk()?;
    Some((u32::from_be_bytes(*width), u32::from_be_bytes(*height)))
}

/// Width, height, and the pixels as in [`Picture`].
#[cfg(any(windows, target_os = "linux", test))]
pub fn read_png(png: &[u8]) -> Result<(u32, u32, Vec<u8>), Failure> {
    let broken =
        |error: DecodingError| Failure::new(FailureKind::Other, "icons.broken").with_detail(error);
    let mut decoder = Decoder::new(std::io::Cursor::new(png));
    decoder.set_transformations(Transformations::normalize_to_color8() | Transformations::ALPHA);
    let mut reader = decoder.read_info().map_err(broken)?;
    let mut pixels = vec![0; reader.output_buffer_size().unwrap_or_default()];
    let frame = reader.next_frame(&mut pixels).map_err(broken)?;
    pixels.truncate(frame.buffer_size());
    if frame.color_type == ColorType::GrayscaleAlpha {
        pixels = pixels
            .as_chunks()
            .0
            .iter()
            .flat_map(|&[grey, alpha]| [grey, grey, grey, alpha])
            .collect();
    }
    Ok((frame.width, frame.height, pixels))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_alpha_is_taken_out_of_the_colours() {
        let rgba = vec![
            10, 20, 30, 255, 64, 32, 0, 128, 0, 0, 0, 0, 200, 10, 10, 100,
        ];
        let picture = Picture::from_premultiplied(2, rgba);
        assert_eq!(
            picture.rgba,
            [
                10, 20, 30, 255, 128, 64, 0, 128, 0, 0, 0, 0, 255, 26, 26, 100
            ]
        );
    }

    #[test]
    fn what_nobody_can_see_makes_no_other_picture() {
        let picture = |rgba: [u8; 4]| Picture {
            side: 1,
            rgba: rgba.to_vec(),
        };
        let one = picture([100, 100, 100, 200]);
        assert!(one.looks_like(&one));
        assert!(one.looks_like(&picture([101, 99, 100, 201])));
        assert!(!one.looks_like(&picture([100, 110, 100, 200])));
        assert!(!one.looks_like(&picture([100, 100, 100, 210])));
        assert!(picture([0, 0, 0, 1]).looks_like(&picture([255, 255, 255, 1])));
        let larger = Picture {
            side: 2,
            rgba: [100, 100, 100, 200].repeat(4),
        };
        assert!(!one.looks_like(&larger));
    }

    #[test]
    fn a_flat_icon_compresses() {
        let picture = Picture {
            side: 104,
            rgba: [30, 90, 200, 255].repeat(104 * 104),
        };
        assert!(picture.png().unwrap().len() < 1000);
    }

    #[test]
    fn a_picture_comes_back_from_its_png_as_it_was() {
        let rgba: Vec<u8> = (0..16 * 16 * 4).map(|at| (at * 37) as u8).collect();
        let picture = Picture {
            side: 16,
            rgba: rgba.clone(),
        };
        let png = picture.png().unwrap();
        assert_eq!(png_size(&png), Some((16, 16)));
        assert_eq!(read_png(&png).unwrap(), (16, 16, rgba));
        assert_eq!(png_size(b"GIF89a"), None);
        assert_eq!(png_size(&png[..20]), None);
        assert!(read_png(&png[..40]).is_err());
    }

    #[test]
    fn a_grey_and_a_coloured_png_are_read_alike() {
        let mut grey = Vec::new();
        let mut encoder = Encoder::new(&mut grey, 2, 1);
        encoder.set_color(ColorType::Grayscale);
        encoder
            .write_header()
            .unwrap()
            .write_image_data(&[5, 250])
            .unwrap();
        let expected = vec![5, 5, 5, 255, 250, 250, 250, 255];
        assert_eq!(read_png(&grey).unwrap(), (2, 1, expected));
    }
}
