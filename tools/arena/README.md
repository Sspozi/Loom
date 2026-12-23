# Perf arena

Make a bench faster, get it merged, win the round. Then the round pays more and the next person has to beat you.

The current records are in [`records.json`](records.json) (`tools/arena/arena table` prints them). Each open bench has an issue with the label [`arena`](https://github.com/TelegramMessenger/Loom/labels/arena).

## Rules

1. **A round** is one bench, one platform and one track. For example: `chat-fling-live`, `macos-ca`, `energy`. Each has its own record and round number.
2. **You win a round** when your merged pull request beats the record by at least 3% on the median, by more than the noise, and the p95 is not worse. Clock speed changes from day to day, so time, energy, GPU time, cycles and both memory tracks are compared with your base, measured in turns with your change, and the record moves by the same percentage. If the base has become slower than the record, you have to make up for that too. Instructions and targets are compared with the record itself. A win on time, energy, GPU time, cycles or either memory track has to repeat in a second measurement, and the smaller of the two gains counts.
3. **Nothing else may get worse** beyond noise: no other track of that bench, no other bench, no other platform that we can measure.
4. **It must still be right.** Tests pass, day and night pictures are identical, no new leaks, no more live allocations, and memory does not grow more after the measured frames (25% and 5 MB of slack). A pull request that edits a bench, its fixture or this tool can't win a round.
5. **Pay.** Round *n* pays 50 × 1.25^(n−1) points, at most 300: 50, 62, 78, 98, 122, 153, 191, 238, 298, 300. A gain of 15% or more pays ×1.5. One pull request earns at most 450 arena points. **GPUI memory pays up to ×3:** a win on the `memory` or `settled-memory` track of a `*-gpui` platform pays ×1.5 from a 15% cut, ×2 from 30% and ×3 from 50%, and a pull request with such a win may earn up to 1,350 arena points. They are added to the normal points for a merged pull request on the [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md).
6. **Regressions.** If your winning change later turns out to have broken or slowed something, the round is taken back and opened again.
7. **Only the reference machine counts.** Your own numbers are for finding out whether an idea works.
8. **First merged wins.** You don't need to claim a bench. If someone else wins the round first, rebase and ask for a new measurement. Rounds count from the first record in `records.json`; earlier changes are already part of it.

Maintainers can set records, but they earn no points.

## Tracks

| Track | Measured as | Win |
|---|---|---|
| `time` | mean frame time of the main and render threads; for screens, all their work | −3% |
| `energy` | energy of the process, from the kernel's counters | −3% |
| `instructions` | instructions of the process. It is the least noisy track, so it decides when time is unclear | −3% |
| `memory` | peak footprint | −3% |
| `settled-memory` | peak footprint in the 5 seconds of scene time (600 frames) after the measured frames, while animations keep running | −3% |
| `cycles` | processor cycles of the process (Windows) | −3% |
| `gpu` | GPU time of the process (GPUI) | −3% |
| `commits` | worst number of Core Animation commits in one frame | reach 1 |
| `submissions` | worst number of GPU submissions in one frame (GPUI) | reach 1 |
| `idle` | submissions per frame while nothing moves (GPUI) | reach 0 |
| `mirror` | `mirrorMs` p99 (GPUI) | reach 1 ms |
| `dropped` | dropped frames (GPUI) | reach 0 |
| `footprint` | GPUI peak memory divided by the Core Animation peak | reach 1.5 |

`settled-memory` has passes of its own on macOS. On Linux and Windows its frames start once the other tracks are read, so those stay what they were. The table also shows how far the footprint grew: the median of the last 60 of those frames minus the footprint before the first, never below zero. It covers `layout` benches; `screens` benches don't have it. There are no rounds on it until a maintainer records it.

A target track pays once, when the bench reaches its target. Commits, submissions and idle submissions are counted in a separate untimed pass of the scene, two passes per side in a duel. "Worst" is the worst frame of any pass, never a median. A track whose noise is above 50% has no record and no rounds; the growth in memory of a small screen is one.

## Try it

```sh
tools/arena/arena run chat-fling-live                        # JSON on stdout
bash Devkit/gpui/build.sh && tools/arena/arena run chat-fling-live --backend gpui
Devkit/desktop/package.sh && tools/arena/arena run chat-fling-live --backend desktop
git worktree add ../loom-base origin/main
tools/arena/arena duel --base ../loom-base chat-fling-live   # base, yours, yours, base, then the verdict
```

`duel` builds both checkouts in Release, takes the pictures, checks the instructions of all other benches, and measures anything doubtful again. Close other apps and builds first, or pass `--quiet` to wait for them. `--auto 4` picks the four benches your change moves most.

## Judging

A maintainer comments `/arena`, or `/arena chat-fling-live search-typing`, on your pull request. The reference machine waits until no other heavy job runs, measures your exact commit against its base, and posts the table. If it stays busy for an hour, it judges only what other jobs can't disturb: instructions, memory, commits and submissions. Ask again later for time and energy. A new push needs a new `/arena`. The round is yours when the pull request is merged.

## Platforms

| Platform | Reference machine | State |
|---|---|---|
| `macos-ca` (Core Animation) | Mac Studio, M5 Ultra | open |
| `macos-gpui` | Mac Studio, M5 Ultra | open |
| `linux-x11`, `linux-wayland` | none that is fixed yet: a shared ARM VM | provisional records |
| `windows` | none that is fixed yet: a shared ARM VM | provisional records |
| Android, iOS | none | not open yet |

On Linux and Windows the same scenes run in [LoomDesktop](../../Devkit/desktop/README.md) with `--backend desktop`. `time` is the processor time of the whole process per frame there, its p95 is the layout and paint of one frame, and Windows and macOS add `cycles`. A macOS build made with `LOOM_BENCH=1` adds `instructions` too. A round on a provisional record is judged by hand.

A win on one platform counts on its own, but it may not slow down another.

## For maintainers

```sh
tools/arena/arena record report.json...                      # first records, from the reference machine
tools/arena/arena win result.json --pr TelegramMessenger/Loom#1 --login name
tools/arena/arena revoke TelegramMessenger/Loom#1
```
