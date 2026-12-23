use super::*;
use flate2::{Compression, write::GzEncoder};
use std::io::Write;

fn check(data: &[u8]) {
    if let Some(media) = Media::open(data) {
        assert!(media.starts.len() <= MAX_FRAMES);
        assert!(media.duration <= MAX_DURATION);
        assert!(media.size.bytes <= MAX_PIXELS * 4);
        let mut buf = vec![0; media.size.bytes];
        let _ = media.render(0.0, &mut buf);
        let _ = media.render(f64::MAX, &mut buf);
    }
}

#[test]
fn truncations_and_bit_flips() {
    for (file, steps) in [
        ("sample.png", 64),
        ("sample.jpg", 64),
        ("sample.webp", 64),
        ("sample.gif", 64),
        ("plane.tgs", 64),
        ("sample.webm", 5),
        ("sample.mp4", 5),
    ] {
        let mut data = std::fs::read(format!("fixtures/{file}")).unwrap();
        assert!(Media::open(&data[..12]).is_none());
        check(&data[..data.len() - 1]);
        for i in 0..steps {
            let pos = i * data.len() / steps;
            check(&data[..pos]);
            data[pos] ^= 1 << (i % 8);
            check(&data);
            data[pos] ^= 1 << (i % 8);
        }
    }
}

fn gzip(json: &[u8]) -> Vec<u8> {
    let mut writer = GzEncoder::new(Vec::new(), Compression::fast());
    writer.write_all(json).unwrap();
    writer.finish().unwrap()
}

#[test]
fn limits_and_bad_headers() {
    for data in [
        gzip(b"{"),
        gzip(&vec![b' '; MAX_LOTTIE_JSON_BYTES + 1]),
        gzip(br#"{"w":999999,"h":512,"fr":30,"ip":0,"op":10,"layers":[]}"#),
        vec![0; MAX_INPUT + 1],
        Vec::new(),
        b"#EXTM3U\nfile:///etc/hosts".to_vec(),
    ] {
        assert!(Media::open(&data).is_none());
    }
    let mut gif = include_bytes!("../fixtures/sample.gif").to_vec();
    gif[6..10].fill(255);
    assert!(Media::open(&gif).is_none());
    assert!(Size::new(0, 1).is_none());
    assert!(Size::new(8192, 8192).is_none());
    assert_eq!(loom_media_open_path((&[255u8][..]).into()), 0);
    assert_eq!(loom_media_open_path(b"fixtures".as_slice().into()), 0);
    let file = tempfile::NamedTempFile::new().unwrap();
    file.as_file().set_len(MAX_INPUT as u64 + 1).unwrap();
    assert_eq!(
        loom_media_open_path(file.path().to_str().unwrap().as_bytes().into()),
        0
    );
}

#[test]
fn bounded_read_distinguishes_exact_fit_from_overflow() {
    let data = vec![0; 65537];
    assert!(read_bounded(data.as_slice(), 65536).is_none());
    assert_eq!(read_bounded(&data[..65536], 65536).unwrap().len(), 65536);
    assert!(read_bounded(&data[..1], 0).is_none());
}

#[test]
fn registered_lottie_json_uses_the_same_limits_and_pixels_as_a_sticker() {
    let sticker = include_bytes!("../fixtures/plane.tgs");
    let json = read_bounded(GzDecoder::new(sticker.as_slice()), MAX_LOTTIE_JSON_BYTES).unwrap();
    let stored = loom_media_open_bytes(sticker.as_slice().into());
    let registered = loom_media_open_lottie_json(&json);

    assert_ne!(stored, 0);
    assert_ne!(registered, 0);
    assert_eq!(loom_media_width(stored), loom_media_width(registered));
    assert_eq!(loom_media_height(stored), loom_media_height(registered));
    assert_eq!(loom_media_frame_count(stored), loom_media_frame_count(registered));

    let size = loom_media_width(stored) as usize * loom_media_height(stored) as usize * 4;
    let mut stored_frame = vec![0; size];
    let mut registered_frame = vec![0; size];
    assert!(loom_media_frame_at(stored, 0.0, stored_frame.as_mut_slice().into()));
    assert!(loom_media_frame_at(registered, 0.0, registered_frame.as_mut_slice().into()));
    assert_eq!(stored_frame, registered_frame);
    loom_media_close(stored);
    loom_media_close(registered);

    assert_eq!(loom_media_open_lottie_json(b"{"), 0);
    assert_eq!(loom_media_open_lottie_json(&vec![b' '; MAX_LOTTIE_JSON_BYTES + 1]), 0);
}
