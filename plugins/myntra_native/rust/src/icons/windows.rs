use std::ffi::c_void;
use std::fs;
use std::path::Path;
use std::ptr::null_mut;
use std::slice;

use quick_xml::events::{BytesStart, Event};
use quick_xml::{Reader, XmlVersion};
use windows_sys::Win32::Graphics::Gdi::{
    BI_RGB, BITMAPINFO, BITMAPINFOHEADER, CreateCompatibleDC, CreateDIBSection, DIB_RGB_COLORS,
    DeleteDC, DeleteObject, GdiFlush, HBITMAP, HDC, HGDIOBJ, SelectObject,
};
use windows_sys::Win32::UI::Shell::{
    SHDefExtractIconW, SHGSI_ICONLOCATION, SHGetStockIconInfo, SHSTOCKICONINFO, SIID_APPLICATION,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{DI_NORMAL, DestroyIcon, DrawIconEx, HICON};

use super::package::{self, App, Logo, Manifest};
use super::picture::{Picture, read_png};
use super::system::{Asked, Drawn, SMALLEST, Source, Subject, state_of};
use crate::base::win::{text_in, wide};
use crate::base::{Failure, FailureKind, os_version};

/// What the system answers for a file without icons.
const S_FALSE: i32 = 1;

pub struct Icons;

pub fn icons() -> Icons {
    Icons
}

impl Source for Icons {
    /// The path of the program, or the general icon.
    type Origin = Option<String>;

    fn locate(&self, asked: &Asked) -> Result<Option<Subject<Self::Origin>>, Failure> {
        if asked.program.is_empty() {
            return Ok(Some(Subject {
                id: "general".to_owned(),
                state: format!("{:?}", os_version::current()),
                origin: None,
            }));
        }
        let program = Path::new(&asked.program);
        if !program.is_absolute() {
            return Ok(None);
        }
        Ok(state_of(program)?.map(|state| Subject {
            id: asked.program.replace('/', "\\").to_lowercase(),
            state,
            origin: Some(asked.program.clone()),
        }))
    }

    fn draw(&self, origin: &Self::Origin, pixels: u32) -> Result<Option<Drawn>, Failure> {
        let Some(program) = origin else {
            return general(pixels);
        };
        match from_package(program, pixels) {
            Some(png) => Ok(Some(Drawn::Own(png))),
            None => from_program(program, 0, pixels),
        }
    }
}

/// Anything that is not as it should be leaves the icon to the program itself.
fn from_package(program: &str, pixels: u32) -> Option<Vec<u8>> {
    let (package, inside) = package::split(program)?;
    let package = Path::new(package);
    let manifest = fs::read_to_string(package.join("AppxManifest.xml")).ok()?;
    read_manifest(&manifest)
        .logos(inside)
        .find_map(|logo| best_version(package, &logo, pixels))
}

fn best_version(package: &Path, logo: &Logo, pixels: u32) -> Option<Vec<u8>> {
    let place = package.join(logo.file.replace('/', "\\"));
    let folder = place.parent()?;
    let files = files_in(folder);
    package::versions(logo, &files, pixels)
        .into_iter()
        .find_map(|file| {
            let png = fs::read(folder.join(file)).ok()?;
            let (width, height, rgba) = read_png(&png).ok()?;
            let is_drawn = rgba.iter().skip(3).step_by(4).any(|&alpha| alpha > 127);
            if width != height || width < SMALLEST || !is_drawn {
                return None;
            }
            match package::with_plate(width, &rgba, logo.plate) {
                Some(plated) => plated.png().ok(),
                None => Some(png),
            }
        })
}

/// Also those one folder further in, as `scale-200\Logo.png`.
fn files_in(folder: &Path) -> Vec<String> {
    let names = |folder: &Path| -> Vec<(String, bool)> {
        fs::read_dir(folder)
            .into_iter()
            .flatten()
            .flatten()
            .map(|entry| {
                let is_folder = entry.file_type().is_ok_and(|kind| kind.is_dir());
                (entry.file_name().to_string_lossy().into_owned(), is_folder)
            })
            .collect()
    };
    let mut files = Vec::new();
    for (name, is_folder) in names(folder) {
        if !is_folder {
            files.push(name);
        } else if name.contains('-') {
            let inside = names(&folder.join(&name)).into_iter();
            files.extend(inside.map(|(file, _)| format!("{name}\\{file}")));
        }
    }
    files
}

fn read_manifest(manifest: &str) -> Manifest {
    let mut reader = Reader::from_str(manifest.trim_start_matches('\u{feff}'));
    let mut read = Manifest::default();
    let mut program = None;
    let mut is_logo = false;
    while let Ok(event) = reader.read_event() {
        match event {
            Event::Start(tag) | Event::Empty(tag) => match tag.local_name().as_ref() {
                "Application" => program = attribute(&tag, "Executable"),
                "VisualElements" => {
                    let logo = attribute(&tag, "Square44x44Logo");
                    let app = program.take().zip(logo).map(|(program, logo)| App {
                        program,
                        logo,
                        background: attribute(&tag, "BackgroundColor").unwrap_or_default(),
                    });
                    read.apps.extend(app);
                }
                name => is_logo = name == "Logo",
            },
            Event::Text(text) if is_logo => {
                read.package = Some(text.trim().to_owned());
                is_logo = false;
            }
            Event::Eof => break,
            _ => {}
        }
    }
    read
}

fn attribute(tag: &BytesStart<'_>, name: &str) -> Option<String> {
    let attribute = tag.try_get_attribute(name).ok()??;
    let value = attribute.normalized_value(XmlVersion::Implicit1_0).ok()?;
    Some(value.into_owned())
}

fn general(pixels: u32) -> Result<Option<Drawn>, Failure> {
    let mut place = SHSTOCKICONINFO {
        cbSize: size_of::<SHSTOCKICONINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: the structure says its own size, and outlives the call.
    let status = unsafe { SHGetStockIconInfo(SIID_APPLICATION, SHGSI_ICONLOCATION, &mut place) };
    if status < 0 {
        return Err(not_read(status));
    }
    from_program(&text_in(&place.szPath), place.iIcon, pixels)
}

fn from_program(program: &str, index: i32, pixels: u32) -> Result<Option<Drawn>, Failure> {
    let file = wide(program);
    let mut icon = null_mut();
    // SAFETY: the name ends in a nul, and all of it outlives the call.
    let status =
        unsafe { SHDefExtractIconW(file.as_ptr(), index, 0, &mut icon, null_mut(), pixels) };
    let icon = Icon(icon);
    if status < 0 {
        return Err(not_read(status));
    }
    if status == S_FALSE || icon.0.is_null() {
        return Ok(None);
    }
    Ok(Some(Drawn::Own(icon.picture(pixels)?.png()?)))
}

fn not_read(status: i32) -> Failure {
    Failure::new(FailureKind::Other, "icons.unreadable").with_os_code(status)
}

struct Icon(HICON);

impl Icon {
    /// Drawn on black and on white, because that needs to know nothing about the icon.
    /// Old ones have a mask in place of an alpha, and the oldest no colours either.
    fn picture(&self, pixels: u32) -> Result<Picture, Failure> {
        let canvas = Canvas::new(pixels)?;
        let mut rgba = self.on(&canvas, 0)?;
        let on_white = self.on(&canvas, 255)?;
        for (pixel, white) in rgba
            .as_chunks_mut()
            .0
            .iter_mut()
            .zip(on_white.as_chunks().0)
        {
            let [blue, green, red, _] = *pixel;
            let [_, lit, _, _] = *white;
            *pixel = [red, green, blue, 255 - lit.saturating_sub(green)];
        }
        Ok(Picture::from_premultiplied(pixels, rgba))
    }

    /// Four bytes a pixel: blue, green, red, and one that means nothing.
    fn on(&self, canvas: &Canvas, ground: u8) -> Result<Vec<u8>, Failure> {
        let side = canvas.side as i32;
        // SAFETY: nothing else uses the memory, and GDI has finished with it.
        unsafe { canvas.pixels().fill(ground) };
        // SAFETY: both handles live as long as their owners.
        let is_drawn = unsafe {
            DrawIconEx(
                canvas.dc,
                0,
                0,
                self.0,
                side,
                side,
                0,
                null_mut(),
                DI_NORMAL,
            )
        };
        if is_drawn == 0 {
            return Err(Failure::last_os("icons.not-drawn"));
        }
        // SAFETY: has no preconditions, and makes this thread's drawing happen now.
        unsafe { GdiFlush() };
        // SAFETY: as above.
        Ok(unsafe { canvas.pixels().to_vec() })
    }
}

impl Drop for Icon {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: ours alone, and not used after this.
            unsafe { DestroyIcon(self.0) };
        }
    }
}

struct Canvas {
    dc: HDC,
    bitmap: HBITMAP,
    before: HGDIOBJ,
    bits: *mut u8,
    side: u32,
}

impl Canvas {
    fn new(side: u32) -> Result<Self, Failure> {
        let layout = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: side as i32,
                // The first row at the top.
                biHeight: -(side as i32),
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB,
                ..Default::default()
            },
            ..Default::default()
        };
        // SAFETY: null asks for one that goes with the screen.
        let dc = unsafe { CreateCompatibleDC(null_mut()) };
        if dc.is_null() {
            return Err(Failure::last_os("icons.not-drawn"));
        }
        let mut canvas = Self {
            dc,
            bitmap: null_mut(),
            before: null_mut(),
            bits: null_mut(),
            side,
        };
        let mut bits: *mut c_void = null_mut();
        // SAFETY: all of it outlives the call, and no section means memory of its own.
        canvas.bitmap =
            unsafe { CreateDIBSection(dc, &layout, DIB_RGB_COLORS, &mut bits, null_mut(), 0) };
        if canvas.bitmap.is_null() || bits.is_null() {
            return Err(Failure::last_os("icons.not-drawn"));
        }
        canvas.bits = bits.cast();
        // SAFETY: both are ours.
        canvas.before = unsafe { SelectObject(dc, canvas.bitmap) };
        Ok(canvas)
    }

    /// # Safety
    ///
    /// GDI must not be drawing, and the slice may not outlive the next drawing.
    #[expect(clippy::mut_from_ref, reason = "the memory is GDI's, not ours")]
    unsafe fn pixels(&self) -> &mut [u8] {
        // SAFETY: that many rows of that many pixels, four bytes each and never padded.
        unsafe { slice::from_raw_parts_mut(self.bits, (self.side * self.side * 4) as usize) }
    }
}

impl Drop for Canvas {
    fn drop(&mut self) {
        // SAFETY: made by `new`, and not used after this. Null is refused harmlessly.
        unsafe {
            if !self.before.is_null() {
                SelectObject(self.dc, self.before);
            }
            if !self.bitmap.is_null() {
                DeleteObject(self.bitmap);
            }
            DeleteDC(self.dc);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows_sys::Win32::UI::WindowsAndMessaging::CreateIcon;

    const MANIFEST: &str = r##"<?xml version="1.0" encoding="utf-8"?>
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10"
         xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10">
  <Identity Name="Some.Terminal" Version="1.2.3.0" />
  <Properties>
    <DisplayName>Terminal</DisplayName>
    <Logo>Images\StoreLogo.png</Logo>
  </Properties>
  <Applications>
    <Application Id="App" Executable="App\Terminal.exe" EntryPoint="x">
      <uap:VisualElements DisplayName="A &amp; B" Square44x44Logo="Images\A&amp;B.png"
                          BackgroundColor="#102030">
        <uap:DefaultTile Wide310x150Logo="Images\Wide.png" />
      </uap:VisualElements>
    </Application>
    <Application Id="Bare" Executable="App\Bare.exe">
      <uap:VisualElements DisplayName="Bare" />
    </Application>
    <Application Id="Other" Executable="App/Other.exe">
      <uap:VisualElements Square44x44Logo="Images/Other.png" />
    </Application>
  </Applications>
</Package>"##;

    fn first_logo(inside: &str) -> String {
        let manifest = read_manifest(MANIFEST);
        manifest.logos(inside).next().unwrap().file
    }

    #[test]
    fn a_manifest_says_which_program_has_which_logo() {
        assert_eq!(first_logo(r"App\Terminal.exe"), r"Images\A&B.png");
        let logos = read_manifest(MANIFEST);
        let plate = logos.logos(r"App\Terminal.exe").next().unwrap().plate;
        assert_eq!(plate, Some([0x10, 0x20, 0x30]));
        assert_eq!(first_logo(r"app\other.exe"), "Images/Other.png");
        assert_eq!(first_logo(r"App\Bare.exe"), r"Images\StoreLogo.png");
        assert_eq!(first_logo(r"App\Helper.exe"), r"Images\StoreLogo.png");
        assert_eq!(
            read_manifest("\u{feff}<Package><Logo>a.png</Logo>")
                .package
                .unwrap(),
            "a.png"
        );
        assert_eq!(read_manifest("not xml <<<"), Manifest::default());
    }

    struct Store {
        dir: tempfile::TempDir,
        program: String,
    }

    impl Store {
        fn new() -> Self {
            let dir = tempfile::tempdir().unwrap();
            let package = dir
                .path()
                .join(r"WindowsApps\Some.Terminal_1.2.3.0_x64__8wekyb");
            fs::create_dir_all(package.join(r"Images\scale-200")).unwrap();
            fs::create_dir_all(package.join("App")).unwrap();
            fs::write(package.join("AppxManifest.xml"), MANIFEST).unwrap();
            let program = package.join(r"App\Terminal.exe");
            fs::copy(r"C:\Windows\explorer.exe", &program).unwrap();
            Self {
                dir,
                program: program.to_string_lossy().into_owned(),
            }
        }

        fn put(&self, file: &str, png: &[u8]) {
            let (package, _) = package::split(&self.program).unwrap();
            fs::write(Path::new(package).join(file), png).unwrap();
        }

        fn draw(&self) -> Vec<u8> {
            match Icons.draw(&Some(self.program.clone()), 104).unwrap() {
                Some(Drawn::Own(png)) => png,
                _ => panic!("it has an icon"),
            }
        }
    }

    fn square(side: u32) -> Vec<u8> {
        let rgba = [side as u8, 2, 3, 255].repeat((side * side) as usize);
        Picture { side, rgba }.png().unwrap()
    }

    #[test]
    fn a_program_of_a_package_has_the_picture_that_fits_best() {
        let store = Store::new();
        store.put(r"Images\A&B.scale-100.png", &square(44));
        assert_eq!(store.draw(), square(44));
        store.put(r"Images\scale-200\A&B.png", &square(88));
        store.put(r"Images\A&B.scale-400.png", &square(176));
        assert_eq!(store.draw(), square(176));
        store.put(
            r"Images\A&B.targetsize-256_altform-unplated.png",
            &square(256),
        );
        store.put(
            r"Images\A&B.targetsize-96_altform-unplated.png",
            &square(96),
        );
        assert_eq!(store.draw(), square(256));
    }

    #[test]
    fn a_white_drawing_of_a_package_can_be_seen() {
        let store = Store::new();
        let mut rgba = vec![0; 88 * 88 * 4];
        rgba[..88 * 40 * 4].fill(255);
        let png = Picture { side: 88, rgba }.png().unwrap();
        store.put(r"Images\A&B.scale-200.png", &png);
        let (side, _, rgba) = read_png(&store.draw()).unwrap();
        assert_eq!(side, 132);
        assert_eq!(rgba[..4], [0x10, 0x20, 0x30, 255]);
    }

    #[test]
    fn without_a_manifest_or_a_picture_the_program_has_its_own_icon() {
        let store = Store::new();
        let own = from_program(&store.program, 0, 104).unwrap();
        let Some(Drawn::Own(own)) = own else {
            panic!("the Explorer has an icon");
        };
        assert_eq!(read_png(&own).unwrap().0, 104);
        assert_eq!(store.draw(), own, "none of the pictures is there");
        store.put(r"Images\A&B.targetsize-96.png", b"broken");
        assert_eq!(store.draw(), own, "the picture cannot be read");
        store.put(r"Images\A&B.targetsize-96.png", &square(1));
        assert_eq!(store.draw(), own, "the picture is there for show");
        let rgba = vec![0; 96 * 96 * 4];
        let nothing = Picture { side: 96, rgba }.png().unwrap();
        store.put(r"Images\A&B.targetsize-96.png", &nothing);
        assert_eq!(store.draw(), own, "the picture shows nothing");
        store.put("AppxManifest.xml", b"<Package>");
        assert_eq!(store.draw(), own, "the manifest says nothing");
        let (package, _) = package::split(&store.program).unwrap();
        fs::remove_file(Path::new(package).join("AppxManifest.xml")).unwrap();
        assert_eq!(store.draw(), own, "there is no manifest");
        drop(store.dir);
    }

    #[test]
    fn a_program_is_the_same_however_its_path_is_written() {
        let locate = |program: &str| {
            let asked = Asked {
                program: program.to_owned(),
                pid: None,
                pixels: 52,
            };
            Icons.locate(&asked).unwrap().map(|subject| subject.id)
        };
        let explorer = locate(r"C:\Windows\explorer.exe").unwrap();
        assert_eq!(locate("c:/WINDOWS/Explorer.EXE").unwrap(), explorer);
        for other in [
            "explorer.exe",
            "System",
            r"C:\Windows\missing.exe",
            r"\Device\a",
        ] {
            assert_eq!(locate(other), None, "{other}");
        }
    }

    #[test]
    fn there_is_a_general_icon_and_a_program_may_have_none() {
        assert!(matches!(Icons.draw(&None, 52), Ok(Some(Drawn::Own(_)))));
        let curl = Some(r"C:\Windows\System32\where.exe".to_owned());
        assert!(matches!(Icons.draw(&curl, 52), Ok(None)));
    }

    /// Two by two: see-through, see-through, black, white.
    #[test]
    fn an_icon_from_before_there_was_an_alpha_keeps_its_shape() {
        let (mask, shape) = ([0b1100_0000, 0, 0, 0], [0, 0, 0b0100_0000, 0]);
        // SAFETY: two rows of two bytes each, which is what one bit a pixel takes.
        let icon = unsafe { CreateIcon(null_mut(), 2, 2, 1, 1, mask.as_ptr(), shape.as_ptr()) };
        assert!(!icon.is_null());
        let picture = Icon(icon).picture(2).unwrap();
        assert_eq!(
            picture.rgba,
            [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255]
        );
    }

    #[test]
    fn an_icon_with_an_alpha_keeps_it() {
        let mask = [0u8; 4];
        let bgra = [0u8, 0, 255, 128, 0, 255, 0, 255, 9, 9, 9, 0, 255, 0, 0, 64];
        // SAFETY: as above, with four bytes a pixel for the colours.
        let icon = unsafe { CreateIcon(null_mut(), 2, 2, 1, 32, mask.as_ptr(), bgra.as_ptr()) };
        assert!(!icon.is_null());
        let rgba = Icon(icon).picture(2).unwrap().rgba;
        assert_eq!(
            rgba,
            [255, 0, 0, 128, 0, 255, 0, 255, 0, 0, 0, 0, 0, 0, 255, 64]
        );
    }
}
