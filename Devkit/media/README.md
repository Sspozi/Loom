# loom_media

The desktop adapter can link the Rust library, static library or dynamic library. The C interface is in [loom_media.h](include/loom_media.h). The [C test](tests/abi.c) exercises the exported symbols.

## Playback

1. Open on a worker with `loom_media_open_path` or `loom_media_open_bytes`. Supply a readable byte span. Paths are trusted UTF-8 filesystem paths without a terminating NUL in the length. Contents are untrusted and identified from the bytes. The library retains no caller pointers. An open failure returns zero.
2. Query width, height, frame count and duration in seconds. Allocate a writable buffer of at least `width * height * 4` bytes. Use size_t arithmetic.
3. Pass monotonic elapsed seconds to `loom_media_clock` with the repeat flag to wrap or clamp playback. The caller controls pause and speed through elapsed time. Still images have duration zero. A Rust host can compare `loom_media_frame_index` for two times and skip a render that would return the same frame.
4. Pass the result to `loom_media_frame_at`. Finite times outside the timeline select the first or last frame. The output is tightly packed, top to bottom, premultiplied RGBA8. False means no valid frame was delivered. A null or short output buffer, a nonfinite time or a stale handle fails.
5. A Rust host that keeps the pixels of a still image can call `loom_media_take_still` instead of step 4. It returns the width, the height and the decoded pixels, without a copy unless another render still holds them, and closes the handle, so the image is not held twice. For animations it returns nothing and leaves the handle open.
6. Call `loom_media_close` when the resource retires. Handles can be used across threads. A render that acquired the resource before close may finish. Each simultaneous render needs its own buffer.

PNG, JPEG and WebP produce still frames. GIF playback uses composited frames and authored delays, with a 10 ms minimum for zero delays. Gzip stickers use Telegram's pinned tlottie CPU renderer on demand. A thread that draws a sticker again within a second keeps its renderer, for up to eight stickers. The next sticker frame on that thread drops the renderers that were not used for a second. A Rust host whose thread may stop drawing calls `loom_media_rest` there every `STICKER_REST` until it returns false. For video, FFmpeg reads a temporary seekable copy and returns raw RGBA and frame timestamps in one invocation. A video that does not fit in the limits below opens with its timestamps only. FFmpeg then decodes it again while it plays, two frames ahead of the last delivered one, and starts again after a loop, a jump back or a jump of more than 60 frames. Opening another long video stops the decoders of those that delivered nothing for two seconds. They start again on demand. WebM uses libvpx VP9 for the alpha plane. MP4 uses H.264. Only the first video stream is decoded for display. GIF and video frames are packed one by one while they decode: runs of equal pixels, and runs that did not change since the frame before, are stored once. A frame is rebuilt from a key frame and changes that together are no larger than it. A clip that does not pack takes as much memory as its RGBA.

## Sounds

`decode_sound` returns a sound as interleaved stereo samples at 48 kHz. It is a Rust function without a C interface. The format comes from the bytes: WAV, Ogg with Vorbis, Opus or FLAC, MP3, AAC or ALAC in MP4, FLAC, CAF and AIFF. Plain WAV with one or two channels is read without FFmpeg. The limit is three minutes.

## Limits

Each input can occupy up to 32 MiB. The canvas allows up to 8192 pixels per edge and 16,777,216 pixels total. The animation limits are 600 frames and 300 seconds. A GIF decodes at open and must fit in 256 MiB of RGBA per handle, counted before packing. A video over 256 MiB of RGBA or 600 frames plays from FFmpeg and can have up to 18,000 frames. Hosts should limit simultaneous opens and release cached handles. TGS allows 4 MiB of decompressed JSON, a 1024-pixel edge and 1–240 fps, with tlottie's parser and renderer budgets.

The FFmpeg process has a 10-second deadline, a 128 MiB single-allocation limit, bounded output pipes and a file-only input protocol list. The library has no OS sandbox or process-wide memory limit. An application accepting arbitrary downloads should apply its own process isolation policy.

## Build and verify

Use a current stable Rust toolchain and FFmpeg with libvpx VP9, H.264, tee, rawvideo and framecrc. Install FFmpeg with Homebrew on macOS or the distribution package on Linux. On Windows, the [setup action](../../.github/actions/setup-ffmpeg/action.yml) installs a checksum-pinned shared build. Keep ffmpeg.exe and its DLLs together. The sidecar checks beside the host executable and then PATH.

Run these commands from Devkit/media.

```sh
cargo build --release --locked
cargo test --release --locked -- --nocapture --test-threads=1
cc -Iinclude tests/abi.c -Ltarget/release -lloom_media -o target/abi
LD_LIBRARY_PATH="$PWD/target/release" target/abi
```

The tests write 71 straight-alpha PNGs to `target/frames`. The timing output reports median open from seven byte-buffer opens and mean frame delivery into a reused caller buffer. Each timestamp is sampled five times for TGS and 1000 times for cached frames. PNG export is outside both measurements.

The 512×512 plane comes from Telegram-Mac's `Assets.xcassets/PlaneLogoPlain.dataset/PlaneLogoPlain.tgs`. FFmpeg generated the 64×48 color and test patterns. The WebP is a lossless conversion of the PNG using the image crate. The GIF delays are 100, 200, 300 and 400 ms. The VP9 fixture has transparent, semitransparent and opaque bands. The H.264 fixture has its index at the end. `long.mp4` has 660 frames of FFmpeg's `testsrc2` with B-frames and a key frame every 120 frames.
