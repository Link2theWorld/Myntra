use std::fmt::Display;
use std::io::Cursor;
use std::path::{Path, PathBuf};

use crate::api::common::Failure;
use crate::base::FailureKind;

const SCALES: [&str; 3] = ["4.0x", "3.0x", "2.0x"];

/// The largest there is, as a file and as what is in it: some desktops take the one
/// and some the other.
#[derive(Debug, PartialEq)]
pub struct Icon {
    pub file: String,
    pub width: i32,
    pub height: i32,
    /// Four bytes for a point, alpha first.
    pub points: Vec<u8>,
}

impl Icon {
    pub fn read(file: &str) -> Result<Self, Failure> {
        let smallest = Self::decode(Path::new(file))?;
        let larger = SCALES
            .iter()
            .filter_map(|scale| beside(file, scale))
            .find_map(|file| Self::decode(&file).ok());
        Ok(larger.unwrap_or(smallest))
    }

    fn decode(file: &Path) -> Result<Self, Failure> {
        let broken = |detail: &dyn Display| {
            Failure::new(FailureKind::Invalid, "tray.icon")
                .with_detail(format!("{}: {detail}", file.display()))
        };
        let data = std::fs::read(file).map_err(|error| broken(&error))?;
        let mut decoder = png::Decoder::new(Cursor::new(data));
        decoder.set_transformations(
            png::Transformations::normalize_to_color8() | png::Transformations::ALPHA,
        );
        let mut reader = decoder.read_info().map_err(|error| broken(&error))?;
        let size = reader
            .output_buffer_size()
            .ok_or_else(|| broken(&"too large"))?;
        let mut points = vec![0; size];
        let frame = reader
            .next_frame(&mut points)
            .map_err(|error| broken(&error))?;
        points.truncate(frame.buffer_size());
        let points = match frame.color_type {
            png::ColorType::Rgba => points
                .as_chunks()
                .0
                .iter()
                .flat_map(|&[red, green, blue, alpha]| [alpha, red, green, blue])
                .collect(),
            png::ColorType::GrayscaleAlpha => points
                .as_chunks()
                .0
                .iter()
                .flat_map(|&[gray, alpha]| [alpha, gray, gray, gray])
                .collect(),
            other => return Err(broken(&format!("{other:?}"))),
        };
        let side = |length: u32| i32::try_from(length).map_err(|error| broken(&error));
        Ok(Self {
            file: file.to_string_lossy().into_owned(),
            width: side(frame.width)?,
            height: side(frame.height)?,
            points,
        })
    }
}

fn beside(file: &str, scale: &str) -> Option<PathBuf> {
    let file = Path::new(file);
    Some(file.parent()?.join(scale).join(file.file_name()?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(file: &Path, side: u32, color: png::ColorType, point: &[u8]) {
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        let mut encoder = png::Encoder::new(std::fs::File::create(file).unwrap(), side, side);
        encoder.set_color(color);
        let mut writer = encoder.write_header().unwrap();
        writer
            .write_image_data(&point.repeat((side * side) as usize))
            .unwrap();
    }

    #[test]
    fn the_largest_is_taken_and_its_alpha_comes_first() {
        let folder = tempfile::tempdir().unwrap();
        let file = folder.path().join("a.png");
        write(&file, 2, png::ColorType::Rgba, &[1, 2, 3, 4]);
        let name = file.to_str().unwrap();
        let icon = Icon::read(name).unwrap();
        assert_eq!((icon.width, icon.height), (2, 2));
        assert_eq!(icon.points[..8], [4, 1, 2, 3, 4, 1, 2, 3]);
        assert_eq!(icon.file, name);

        let larger = folder.path().join("3.0x/a.png");
        write(&larger, 6, png::ColorType::Grayscale, &[9]);
        std::fs::create_dir(folder.path().join("4.0x")).unwrap();
        std::fs::write(folder.path().join("4.0x/a.png"), "not a picture").unwrap();
        let icon = Icon::read(name).unwrap();
        assert_eq!(icon.width, 6);
        assert_eq!(icon.points[..4], [255, 9, 9, 9]);
        assert_eq!(icon.file, larger.to_str().unwrap());
    }

    #[test]
    fn the_one_at_scale_1_has_to_be_there() {
        let folder = tempfile::tempdir().unwrap();
        write(
            &folder.path().join("2.0x/a.png"),
            4,
            png::ColorType::Rgba,
            &[1, 2, 3, 4],
        );
        let name = folder.path().join("a.png");
        let failure = Icon::read(name.to_str().unwrap()).unwrap_err();
        assert_eq!(failure.code, "tray.icon");
        assert!(failure.detail.contains(name.to_str().unwrap()));
    }

    #[test]
    fn every_icon_of_ours_can_be_read() {
        let folder = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../../assets/images/tray/unix"
        );
        for number in 1..=6 {
            let icon = Icon::read(&format!("{folder}/status_{number}.png")).unwrap();
            assert_eq!((icon.width, icon.height), (72, 72));
            assert_eq!(icon.points.len(), 72 * 72 * 4);
            assert!(icon.file.contains("/4.0x/"));
        }
    }
}
