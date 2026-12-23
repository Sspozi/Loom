# Contributing to Loom

Open pull requests against `main`. Only finished work, no drafts. The [house rules](README.md#contributing) apply to every change:

- **No unsafe code**, not for speed and not in tests or benches. `scripts/unsafe-diff.sh` checks the lines you add.
- No comments in code; clear names instead.
- No product views in the engine: new element kinds are generic primitives only, and product visuals go in a host prelude. `Tests/Fixtures/element-kinds.json` only shrinks.
- A performance change states its measured before and after numbers, in Release.

Run the tests with `swift test`.

## Perf arena

Speed work is a game with rounds. Every bench in [`Benchmarks/LoomLayoutBench`](Benchmarks/LoomLayoutBench/README.md) has a record per platform for time, energy, instructions, memory, GPU time and commits per frame.

- **Win a round:** beat a record by at least 3%, beyond noise, with a p95 that is not worse, and get merged.
- **Break nothing:** no other track, bench or platform gets worse, all tests pass, and day and night pictures stay identical.
- **Pay:** round *n* pays 50 × 1.25^(n−1) points, up to 300. A gain of 15% or more pays ×1.5. Points go to the [leaderboard](https://github.com/TelegramMessenger/telegram-macos/blob/loom/LEADERBOARD.md).
- **A regression** traced to a winning change takes the round back and opens it again.
- **Only the reference machine counts.** A maintainer starts it with `/arena` on your pull request.

```sh
tools/arena/arena table chat-fling-live
tools/arena/arena run chat-fling-live
git worktree add ../loom-base origin/main && tools/arena/arena duel --base ../loom-base chat-fling-live
```

Pick a bench from the issues labelled [`arena`](https://github.com/TelegramMessenger/Loom/labels/arena). The full rules are in [`tools/arena/README.md`](tools/arena/README.md).
