use ffmpeg_sidecar::{child::FfmpegChild, command::FfmpegCommand};
use std::{
    io::Read,
    process::{ChildStderr, ChildStdout},
    sync::mpsc::{Receiver, sync_channel},
    thread,
    time::{Duration, Instant},
};

const DEADLINE: Duration = Duration::from_secs(10);

pub(super) fn command() -> FfmpegCommand {
    let mut command = FfmpegCommand::new();
    command
        .hide_banner()
        .args(["-loglevel", "quiet", "-nostdin", "-nostats", "-xerror"])
        .args(["-max_alloc", "134217728", "-protocol_whitelist", "file"])
        .args(["-max_streams", "8"]);
    command
}

pub(super) fn run<T: Send + 'static>(
    mut command: FfmpegCommand,
    output: impl FnOnce(ChildStdout) -> Option<T> + Send + 'static,
    metadata: impl FnOnce(ChildStderr) -> Option<Vec<u8>> + Send + 'static,
) -> Option<(T, Vec<u8>)> {
    let mut child = command.spawn().ok()?;
    let stdout = child.take_stdout()?;
    let stderr = child.take_stderr()?;
    let deadline = Instant::now() + DEADLINE;
    let output = thread::Builder::new().spawn(move || output(stdout));
    let metadata = thread::Builder::new().spawn(move || metadata(stderr));
    let success = loop {
        match child.as_inner_mut().try_wait() {
            Ok(Some(status)) => break status.success(),
            Ok(None) if output.is_ok() && metadata.is_ok() && Instant::now() < deadline => {
                thread::sleep(Duration::from_millis(2));
            }
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                break false;
            }
        }
    };
    let output = output.ok()?.join().ok()?;
    let metadata = metadata.ok()?.join().ok()?;
    success.then_some((output?, metadata?))
}

pub(super) struct Frames {
    child: FfmpegChild,
    ready: Receiver<Vec<u8>>,
}

impl Frames {
    pub(super) fn start(mut command: FfmpegCommand, bytes: usize) -> Option<Self> {
        let mut child = command.spawn().ok()?;
        let (send, ready) = sync_channel(1);
        let output = child.take_stdout();
        let frames = Self { child, ready };
        let mut output = output?;
        let read = move || {
            let mut frame = vec![0; bytes];
            while output.read_exact(&mut frame).is_ok() && send.send(frame).is_ok() {
                frame = vec![0; bytes];
            }
        };
        thread::Builder::new().spawn(read).ok()?;
        Some(frames)
    }

    pub(super) fn next(&self) -> Option<Vec<u8>> {
        self.ready.recv_timeout(DEADLINE).ok()
    }
}

impl Drop for Frames {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
