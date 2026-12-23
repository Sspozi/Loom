use png::{BitDepth, ColorType, Decoder, Limits, Transformations};
use resvg::{
    tiny_skia::{Pixmap, Transform},
    usvg::{ImageHrefResolver, Options, Resolvers, Tree},
};
use safer_ffi::prelude::*;
use std::{
    cell::RefCell,
    fs::File,
    io::{BufReader, Read, Seek},
    path::Path,
    time::Duration,
};
use zbus::{
    blocking::connection::Builder,
    zvariant::{OwnedValue, Value},
};

const SIDE_LIMIT: u32 = 1024;
const FILE_LIMIT: u64 = 8 << 20;
const DECODE_LIMIT: usize = 32 << 20;
const TEXT_LIMIT: usize = 16 << 10;
const PORTAL: &str = "org.freedesktop.portal.Desktop";
const SETTINGS: &str = "org.freedesktop.portal.Settings";
const THEMES: [(&str, &str); 2] = [("org.gnome.desktop.interface", "icon-theme"), ("org.kde.kdeglobals.Icons", "Theme")];

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LoomFilePicture {
    width: u32,
    height: u32,
    uri: u32,
    modified: u32,
}

#[derive(Debug, PartialEq)]
struct Picture {
    width: u32,
    height: u32,
    pixels: Vec<u8>,
    uri: String,
    modified: String,
}

thread_local! {
    static OPENED: RefCell<Vec<u8>> = const { RefCell::new(Vec::new()) };
}

fn premultiplied(pixel: [u8; 4]) -> [u8; 4] {
    let [red, green, blue, alpha] = pixel;
    let scaled = |channel: u8| ((u32::from(channel) * u32::from(alpha) + 127) / 255) as u8;
    [scaled(red), scaled(green), scaled(blue), alpha]
}

fn png(source: impl Read + Seek, side: u32) -> Option<Picture> {
    let mut decoder = Decoder::new_with_limits(BufReader::new(source), Limits { bytes: DECODE_LIMIT });
    decoder.set_transformations(Transformations::normalize_to_color8() | Transformations::ALPHA);
    let mut reader = decoder.read_info().ok()?;
    let (width, height) = reader.info().size();
    if width.max(height) > side {
        return None;
    }
    let mut decoded = vec![0; reader.output_buffer_size()?];
    let frame = reader.next_frame(&mut decoded).ok()?;
    decoded.truncate(frame.buffer_size());
    let pixels = match (frame.color_type, frame.bit_depth) {
        (ColorType::Rgba, BitDepth::Eight) => decoded.as_chunks().0.iter().flat_map(|pixel| premultiplied(*pixel)).collect(),
        (ColorType::GrayscaleAlpha, BitDepth::Eight) => {
            decoded.as_chunks().0.iter().flat_map(|[gray, alpha]| premultiplied([*gray, *gray, *gray, *alpha])).collect()
        }
        _ => return None,
    };
    reader.finish().ok()?;
    let text = |key: &str| {
        let texts = &reader.info().uncompressed_latin1_text;
        texts.iter().find(|text| text.keyword == key && text.text.len() <= TEXT_LIMIT).map(|text| text.text.clone()).unwrap_or_default()
    };
    Some(Picture { width, height, pixels, uri: text("Thumb::URI"), modified: text("Thumb::MTime") })
}

fn svg(data: &[u8], side: u32) -> Option<Picture> {
    let image_href = ImageHrefResolver { resolve_data: Box::new(|_, _, _, _| None), resolve_string: Box::new(|_, _, _| None) };
    let tree = Tree::from_data(data, &Options::default(), &Resolvers { image_href, ..Resolvers::default() }).ok()?;
    let scale = side as f32 / tree.size().width().max(tree.size().height());
    let length = |length: f32| ((length * scale).round() as u32).clamp(1, side);
    let mut pixmap = Pixmap::new(length(tree.size().width()), length(tree.size().height()))?;
    resvg::render(&tree, Transform::from_scale(scale, scale), &mut pixmap.as_mut());
    Some(Picture { width: pixmap.width(), height: pixmap.height(), pixels: pixmap.take(), uri: String::new(), modified: String::new() })
}

fn picture(path: &Path, side: u32) -> Option<Picture> {
    let side = Some(side).filter(|side| (1..=SIDE_LIMIT).contains(side))?;
    let details = path.metadata().ok().filter(|details| details.is_file() && details.len() <= FILE_LIMIT)?;
    let mut file = File::open(path).ok()?;
    if path.extension().is_some_and(|extension| extension.eq_ignore_ascii_case("svg")) {
        let mut data = Vec::with_capacity(details.len() as usize);
        file.take(FILE_LIMIT).read_to_end(&mut data).ok()?;
        svg(&data, side)
    } else {
        png(&mut file, side)
    }
}

fn themed(name: &str) -> bool {
    !name.is_empty() && name.len() <= 255 && !name.starts_with('.') && !name.contains(['/', '\0'])
}

fn name(value: &Value) -> Option<String> {
    match value {
        Value::Value(inner) => name(inner),
        Value::Str(text) => Some(text.to_string()).filter(|text| themed(text)),
        _ => None,
    }
}

#[ffi_export]
pub fn loom_file_picture(path: char_p::Ref<'_>, pixels: u32) -> LoomFilePicture {
    let picture = picture(Path::new(path.to_str()), pixels);
    OPENED.with_borrow_mut(|opened| {
        opened.clear();
        picture.map_or_else(LoomFilePicture::default, |picture| {
            opened.extend(picture.pixels);
            opened.extend(picture.uri.as_bytes());
            opened.extend(picture.modified.as_bytes());
            LoomFilePicture { width: picture.width, height: picture.height, uri: picture.uri.len() as u32, modified: picture.modified.len() as u32 }
        })
    })
}

#[ffi_export]
pub fn loom_file_picture_read(mut buffer: c_slice::Mut<'_, u8>) -> bool {
    let opened = OPENED.take();
    let fits = !opened.is_empty() && opened.len() == buffer.len();
    if fits {
        buffer.copy_from_slice(&opened);
    }
    fits
}

#[ffi_export]
pub fn loom_file_icon_theme(found: extern "C" fn(char_p::Raw)) {
    let Ok(connection) = Builder::session().and_then(|builder| builder.method_timeout(Duration::from_secs(1)).build()) else { return };
    let theme = THEMES.iter().find_map(|setting| {
        let reply = connection.call_method(Some(PORTAL), "/org/freedesktop/portal/desktop", Some(SETTINGS), "Read", setting).ok()?;
        reply.body().deserialize::<OwnedValue>().ok().and_then(|value| name(&value))
    });
    if let Some(theme) = theme.and_then(|theme| char_p::Box::try_from(theme).ok()) {
        found(theme.as_ref().into());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use png::Encoder;
    use std::io::Cursor;

    fn encoded(color: ColorType, width: u32, data: &[u8]) -> Vec<u8> {
        let mut bytes = Vec::new();
        let mut encoder = Encoder::new(&mut bytes, width, 1);
        encoder.set_color(color);
        encoder.add_text_chunk("Thumb::URI".into(), "file:///tmp/a%20b.pdf".into()).unwrap();
        encoder.add_text_chunk("Thumb::MTime".into(), "1700000000".into()).unwrap();
        encoder.write_header().unwrap().write_image_data(data).unwrap();
        bytes
    }

    #[test]
    fn a_thumbnail_has_premultiplied_pixels_and_its_texts() {
        let bytes = encoded(ColorType::Rgba, 2, &[200, 100, 0, 128, 9, 9, 9, 0]);
        let picture = png(Cursor::new(&bytes), 128).unwrap();
        assert_eq!(picture.pixels, [100, 50, 0, 128, 0, 0, 0, 0]);
        assert_eq!((picture.width, picture.height), (2, 1));
        assert_eq!((picture.uri.as_str(), picture.modified.as_str()), ("file:///tmp/a%20b.pdf", "1700000000"));
    }

    #[test]
    fn opaque_and_gray_pictures_become_rgba() {
        assert_eq!(png(Cursor::new(encoded(ColorType::Rgb, 1, &[1, 2, 3])), 8).unwrap().pixels, [1, 2, 3, 255]);
        assert_eq!(png(Cursor::new(encoded(ColorType::Grayscale, 1, &[7])), 8).unwrap().pixels, [7, 7, 7, 255]);
    }

    #[test]
    fn large_and_broken_pictures_are_refused() {
        let bytes = encoded(ColorType::Rgb, 2, &[1, 2, 3, 4, 5, 6]);
        assert_eq!(png(Cursor::new(&bytes), 1), None);
        for length in [0, 8, 40, bytes.len() / 2] {
            assert_eq!(png(Cursor::new(&bytes[..length]), 8), None);
        }
    }

    #[test]
    fn a_vector_icon_fills_the_longer_side() {
        let picture = svg(br##"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="2"><rect width="4" height="2" fill="#f00"/></svg>"##, 32).unwrap();
        assert_eq!((picture.width, picture.height), (32, 16));
        assert_eq!(picture.pixels[..4], [255, 0, 0, 255]);
    }

    #[test]
    fn a_vector_icon_does_not_open_other_files() {
        let path = std::env::temp_dir().join(format!("loom-icon-{}.svg", std::process::id()));
        std::fs::write(&path, r##"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4" fill="#0f0"/></svg>"##).unwrap();
        let icon = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><image href="{}" width="4" height="4"/></svg>"#, path.display());
        assert!(svg(icon.as_bytes(), 4).unwrap().pixels.iter().all(|byte| *byte == 0));
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn a_picture_is_read_once_into_a_buffer_of_its_size() {
        OPENED.set(vec![7, 9]);
        let mut small = [0u8; 1];
        assert!(!loom_file_picture_read((&mut small[..]).into()));
        OPENED.set(vec![7, 9]);
        let mut exact = [0u8; 2];
        assert!(loom_file_picture_read((&mut exact[..]).into()));
        assert_eq!(exact, [7, 9]);
        assert!(!loom_file_picture_read((&mut exact[..]).into()));
    }

    #[test]
    fn theme_names_cannot_leave_the_icon_folder() {
        assert_eq!(name(&Value::Value(Box::new(Value::from("Adwaita")))), Some("Adwaita".into()));
        for theme in ["", "..", "../etc", "a/b"] {
            assert_eq!(name(&Value::from(theme)), None);
        }
        assert_eq!(name(&Value::from(7u32)), None);
    }
}
