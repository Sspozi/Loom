use super::{
    MAX_DURATION, MAX_FRAMES, MAX_INFO, MAX_PIXELS, Media, SECOND, Size, Source, frames::Frames,
    premultiply, process, read_bounded,
};
use ffmpeg_sidecar::command::FfmpegCommand;
use std::{
    io::{BufRead, BufReader, Read, Write},
    process::{ChildStderr, ChildStdout},
    sync::{
        Arc, LazyLock, Mutex, Weak,
        mpsc::{Receiver, Sender, channel},
    },
    time::{Duration, Instant},
};
use tempfile::NamedTempFile;

const MAX_CLIP_FRAMES: usize = 18_000;
const MAX_TIMELINE: usize = 2 << 20;
const MAX_SKIP: usize = 60;
const IDLE: Duration = Duration::from_secs(2);

struct Input {
    file: NamedTempFile,
    demuxer: &'static str,
    decoder: &'static str,
}

impl Input {
    fn new(data: &[u8], demuxer: &'static str, decoder: &'static str) -> Option<Self> {
        let mut file = NamedTempFile::new().ok()?;
        file.write_all(data).ok()?;
        Some(Self {
            file,
            demuxer,
            decoder,
        })
    }

    fn command(&self, from: Option<i64>, frames: usize) -> FfmpegCommand {
        let mut command = process::command();
        command
            .args(["-max_pixels", &MAX_PIXELS.to_string()])
            .args(["-codec_whitelist", self.decoder, "-threads", "1"])
            .args(["-f", self.demuxer, "-c:v", self.decoder]);
        if let Some(from) = from {
            command.args(["-ss", &format!("{from}us")]);
        }
        command
            .arg("-i")
            .arg(self.file.path())
            .args(["-map", "0:v:0", "-map_metadata", "-1", "-threads", "1"])
            .args(["-frames:v", &frames.to_string()])
            .args(["-vf", "scale=round(iw*sar):ih"])
            .args(["-fps_mode", "passthrough", "-enc_time_base", "1:1000000"])
            .args(["-pix_fmt", "rgba", "-c:v", "rawvideo"]);
        command
    }

    fn whole(&self) -> Option<Media> {
        let mut command = self.command(None, MAX_FRAMES + 1);
        command.args([
            "-f",
            "tee",
            "[f=framecrc:flush_packets=1]pipe:2|[f=rawvideo]pipe:1",
        ]);
        let (send, size) = channel();
        let (frames, info) = process::run(
            command,
            |output| read_frames(output, size),
            |info| read_info(info, send),
        )?;
        from_streams(std::str::from_utf8(&info).ok()?, frames)
    }

    fn streamed(self) -> Option<Media> {
        let mut command = self.command(None, MAX_CLIP_FRAMES + 1);
        command.args(["-f", "framecrc", "pipe:1"]);
        let (info, _) = process::run(
            command,
            |output| read_bounded(output, MAX_TIMELINE),
            |info| read_bounded(info, MAX_INFO),
        )?;
        let Timeline {
            size,
            first,
            starts,
            duration,
        } = timeline(std::str::from_utf8(&info).ok()?, MAX_CLIP_FRAMES)?;
        (duration <= MAX_DURATION).then(|| Media {
            size,
            starts,
            duration,
            source: Source::Clip(Clip {
                input: self,
                first,
                player: Arc::default(),
            }),
        })
    }
}

pub(super) fn decode(data: &[u8], demuxer: &'static str, decoder: &'static str) -> Option<Media> {
    let input = Input::new(data, demuxer, decoder)?;
    input.whole().or_else(|| input.streamed())
}

struct Player {
    frames: process::Frames,
    next: usize,
    pixels: Vec<u8>,
    used: Instant,
}

type Seat = Mutex<Option<Player>>;

static SEATS: LazyLock<Mutex<Vec<Weak<Seat>>>> = LazyLock::new(Default::default);

pub(super) struct Clip {
    input: Input,
    first: i64,
    player: Arc<Seat>,
}

impl Clip {
    pub(super) fn render(&self, index: usize, starts: &[u64], out: &mut [u8]) -> Option<()> {
        let mut seat = self.player.lock().ok()?;
        let near = seat
            .as_ref()
            .is_some_and(|player| (player.next..=player.next + MAX_SKIP).contains(&(index + 1)));
        let mut player = match seat.take() {
            Some(player) if near => player,
            _ => self.start(index, starts, out.len())?,
        };
        while player.next <= index {
            player.pixels = player.frames.next()?;
            player.next += 1;
            if player.next > index && self.input.decoder != "h264" {
                premultiply(&mut player.pixels);
            }
        }
        out.copy_from_slice(&player.pixels);
        player.used = Instant::now();
        *seat = Some(player);
        Some(())
    }

    fn start(&self, index: usize, starts: &[u64], bytes: usize) -> Option<Player> {
        let mut seats = SEATS.lock().ok()?;
        seats.retain(|seat| {
            let Some(seat) = seat.upgrade() else {
                return false;
            };
            if Arc::ptr_eq(&seat, &self.player) {
                return false;
            }
            let Ok(mut player) = seat.try_lock() else {
                return true;
            };
            player.take_if(|player| player.used.elapsed() > IDLE);
            player.is_some()
        });
        seats.push(Arc::downgrade(&self.player));
        drop(seats);
        let from = index
            .checked_sub(1)
            .map(|before| self.first + starts[before].midpoint(starts[index]) as i64);
        let mut command = self.input.command(from, starts.len() - index);
        command.args(["-f", "rawvideo", "pipe:1"]);
        Some(Player {
            frames: process::Frames::start(command, bytes)?,
            next: index,
            pixels: Vec::new(),
            used: Instant::now(),
        })
    }
}

struct Timeline {
    size: Size,
    first: i64,
    starts: Vec<u64>,
    duration: u64,
}

fn read_info(info: ChildStderr, size: Sender<Size>) -> Option<Vec<u8>> {
    let mut info = BufReader::new(info);
    let mut header = Vec::new();
    loop {
        let start = header.len();
        let mut line = info.by_ref().take((MAX_INFO - start) as u64);
        if line.read_until(b'\n', &mut header).ok()? == 0 {
            break;
        }
        if let Some(found) = dimensions(std::str::from_utf8(&header[start..]).ok()?) {
            size.send(found).ok()?;
            break;
        }
    }
    drop(size);
    read_bounded(header.as_slice().chain(info), MAX_INFO)
}

fn read_frames(mut output: ChildStdout, size: Receiver<Size>) -> Option<Frames> {
    let mut frames = Frames::new(size.recv().ok()?);
    let mut frame = Vec::new();
    loop {
        frame.clear();
        let mut input = output.by_ref().take(frames.size.bytes as u64);
        if input.read_to_end(&mut frame).ok()? == 0 {
            return Some(frames);
        }
        frame = frames.push(frame)?;
    }
}

fn dimensions(info: &str) -> Option<Size> {
    let dimensions = info
        .lines()
        .find_map(|line| line.strip_prefix("#dimensions 0: "))?;
    let (w, h) = dimensions.split_once('x')?;
    Size::new(w.parse().ok()?, h.parse().ok()?)
}

fn from_streams(info: &str, frames: Frames) -> Option<Media> {
    let timeline = timeline(info, MAX_FRAMES)?;
    Media::animation(timeline.starts, timeline.duration, frames)
}

fn timeline(info: &str, limit: usize) -> Option<Timeline> {
    let size = dimensions(info)?;
    if !info.lines().any(|line| line == "#tb 0: 1/1000000") {
        return None;
    }
    let mut first = None;
    let mut starts = Vec::new();
    let mut delay = 0;
    for line in info.lines().filter(|s| !s.starts_with('#')) {
        let mut fields = line.split(',').map(str::trim);
        if fields.next()? != "0" || starts.len() >= limit {
            return None;
        }
        let pts: i64 = fields.nth(1)?.parse().ok()?;
        let start = u64::try_from(pts.checked_sub(*first.get_or_insert(pts))?).ok()?;
        delay = fields.next()?.parse::<u64>().ok()?;
        if fields.next()?.parse::<usize>().ok()? != size.bytes
            || starts.last().is_some_and(|&previous| start <= previous)
        {
            return None;
        }
        starts.push(start);
    }
    let last = *starts.last()?;
    if delay <= 1 {
        delay = starts
            .iter()
            .rev()
            .nth(1)
            .map_or(SECOND / 30, |&prev| last - prev);
    }
    Some(Timeline {
        size,
        first: first?,
        starts,
        duration: last.checked_add(delay)?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::MAX_OUTPUT;

    fn black(count: usize) -> Frames {
        let mut frames = Frames::new(Size::new(1, 1).unwrap());
        for _ in 0..count {
            frames.push(vec![0; 4]).unwrap();
        }
        frames
    }

    #[test]
    fn variable_pts_and_malformed_output() {
        let header = "#dimensions 0: 1x1\n#tb 0: 1/1000000\n";
        let valid = format!("{header}0,0,90,10,4,0\n0,0,100,35,4,0\n0,0,135,25,4,0");
        let media = from_streams(&valid, black(3)).unwrap();
        assert_eq!(media.starts, [0, 10, 45]);
        assert_eq!(media.duration, 70);
        assert!(from_streams(&valid, black(2)).is_none());
        for bad in [
            "",
            "0,0,0,10,4,0\n0,0,-1,10,4,0",
            "0,0,0,10,7,0",
            "0,0,-1,10,4,0\n0,0,9223372036854775807,10,4,0",
            "0,0,0,10,4,0\n0,0,5,18446744073709551615,4,0",
        ] {
            assert!(from_streams(&format!("{header}{bad}"), black(2)).is_none());
        }
    }

    #[test]
    #[cfg(unix)]
    fn a_partial_last_frame_is_refused() {
        for (bytes, count) in [("12345678", Some(2)), ("1234567", None)] {
            let mut child = std::process::Command::new("printf")
                .arg(bytes)
                .stdout(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            let (send, size) = channel();
            send.send(Size::new(1, 1).unwrap()).unwrap();
            let frames = read_frames(child.stdout.take().unwrap(), size);
            assert_eq!(frames.map(|frames| frames.len()), count);
            child.wait().unwrap();
        }
    }

    fn assert_streams_like_whole(
        name: &str,
        demuxer: &'static str,
        decoder: &'static str,
        order: &[usize],
    ) {
        let data = std::fs::read(format!("fixtures/{name}")).unwrap();
        let input = Input::new(&data, demuxer, decoder).unwrap();
        let mut command = input.command(None, MAX_CLIP_FRAMES);
        command.args(["-f", "rawvideo", "pipe:1"]);
        let mut whole = process::run(
            command,
            |output| read_bounded(output, MAX_OUTPUT),
            |info| read_bounded(info, MAX_INFO),
        )
        .unwrap()
        .0;
        premultiply(&mut whole);
        let clip = input.streamed().unwrap();
        let bytes = clip.size.bytes;
        assert_eq!(whole.len(), bytes * clip.starts.len());
        let mut out = vec![0; bytes];
        for index in (0..clip.starts.len()).chain(order.iter().copied()) {
            clip.render(clip.starts[index] as f64 / SECOND as f64, &mut out)
                .unwrap_or_else(|| panic!("{name} {index}"));
            assert!(
                out == whole[index * bytes..(index + 1) * bytes],
                "{name} {index}"
            );
        }
    }

    #[test]
    fn a_clip_plays_the_same_frames_in_any_order() {
        assert_streams_like_whole(
            "long.mp4",
            "mov",
            "h264",
            &[0, 0, 1, 59, 400, 399, 120, 119, 658, 659, 2],
        );
        assert_streams_like_whole("sample.mp4", "mov", "h264", &[3, 1, 4, 0]);
        assert_streams_like_whole("sample.webm", "matroska", "libvpx-vp9", &[3, 1, 4, 0]);
    }

    #[test]
    fn a_clip_over_the_frame_limit_opens_with_its_whole_timeline() {
        let media = Media::open(include_bytes!("../fixtures/long.mp4")).unwrap();
        assert!(matches!(media.source, Source::Clip(_)));
        assert_eq!((media.starts.len(), media.duration), (660, 22 * SECOND));
    }

    #[test]
    fn an_idle_clip_gives_up_its_decoder_and_plays_on() {
        let data = include_bytes!("../fixtures/long.mp4");
        let open = || Input::new(data, "mov", "h264").unwrap().streamed().unwrap();
        let playing = |media: &Media| matches!(&media.source, Source::Clip(clip) if clip.player.lock().unwrap().is_some());
        let (first, second, third) = (open(), open(), open());
        let (mut before, mut after) = (vec![0; first.size.bytes], vec![0; first.size.bytes]);
        first.render(9., &mut before).unwrap();
        second.render(0., &mut after).unwrap();
        assert!(playing(&first) && playing(&second));
        if let Source::Clip(clip) = &first.source {
            clip.player.lock().unwrap().as_mut().unwrap().used -= IDLE * 2;
        }
        third.render(0., &mut after).unwrap();
        assert!(!playing(&first) && playing(&second) && playing(&third));
        first.render(9., &mut after).unwrap();
        assert!(before == after);
    }
}
