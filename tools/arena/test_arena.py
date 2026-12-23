import copy
import importlib.machinery
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import types
import unittest
from unittest.mock import patch

HOME = pathlib.Path(__file__).resolve().parent
loader = importlib.machinery.SourceFileLoader("arena", str(HOME / "arena"))
arena = importlib.util.module_from_spec(importlib.util.spec_from_loader("arena", loader))
loader.exec_module(arena)


def report(value, **changes):
    tracks = {"time": arena.track([value * k for k in (1, 1.004, 0.996)], [value * 1.5] * 3), "instructions": arena.track([100, 100.1, 99.9]), "commits": arena.track([3])}
    bench = {"tracks": tracks, "heap": 10, "failed": {}, **changes}
    return {"repository": "r", "platform": "macos-ca", "commit": "c" * 40, "date": "2026-12-22", "machine": {"model": "m", "system": "s"}, "benches": {"fling": bench}}


class Rounds(unittest.TestCase):
    def test_each_round_pays_a_quarter_more_up_to_the_cap(self):
        self.assertEqual([arena.points(n, 0.05) for n in range(1, 11)], [50, 62, 78, 98, 122, 153, 191, 238, 298, 300])

    def test_a_large_gain_pays_half_more(self):
        self.assertEqual(arena.points(1, 0.15), 75)
        self.assertEqual(arena.points(20, 0.5), 450)
        self.assertEqual(arena.points(1, 0.5, "memory", "macos-gpui"), 150)
        self.assertEqual(arena.points(1, 0.3, "memory", "macos-gpui"), 100)
        self.assertEqual(arena.points(1, 0.15, "memory", "macos-gpui"), 75)
        self.assertEqual(arena.points(1, 0.5, "memory", "macos-ca"), 75)
        self.assertEqual(arena.points(1, 0.5, "settled-memory", "macos-gpui"), 150)
        self.assertEqual(arena.points(1, 0.5, "time", "macos-gpui"), 75)
        self.assertEqual(arena.cap([{"track": "memory", "gain": 0.6}], "macos-gpui"), 1350)


class Judging(unittest.TestCase):
    def test_the_same_numbers_win_nothing(self):
        result = arena.compare(report(10), report(10))
        self.assertFalse(result["passed"])
        self.assertEqual(result["worse"], [])

    def test_a_clear_gain_wins_the_first_round(self):
        result = arena.compare(report(10), report(9))
        self.assertTrue(result["passed"])
        self.assertEqual([(r["track"], r["round"], r["points"]) for r in result["wins"]], [("time", 1, 50)])

    def test_two_percent_is_not_enough(self):
        self.assertFalse(arena.compare(report(10), report(9.8))["passed"])

    def test_a_gain_inside_the_noise_is_not_a_win(self):
        head = report(9)
        head["benches"]["fling"]["tracks"]["time"]["batches"] = [[8, 9, 10], [10, 9.6, 8.2]]
        self.assertFalse(arena.compare(report(10), head)["passed"])

    def test_another_track_getting_worse_blocks_the_win(self):
        head = report(9)
        head["benches"]["fling"]["tracks"]["instructions"] = arena.track([110, 110.1, 109.9])
        result = arena.compare(report(10), head)
        self.assertFalse(result["passed"])
        self.assertEqual([r["track"] for r in result["worse"]], ["instructions"])

    def test_another_bench_getting_worse_blocks_the_win(self):
        one, two = report(10)["benches"], report(10)["benches"]
        two["fling"]["tracks"]["instructions"] = arena.track([110, 110.1, 109.9])
        self.assertFalse(arena.compare(report(10), report(9), ({"grid": one["fling"]}, {"grid": two["fling"]}))["passed"])

    def test_pictures_heap_failures_and_edited_benches_block_the_win(self):
        changed = {"compared": 1, "unsteady": 0, "changed": ["fling/1-day.png"], "missing": []}
        self.assertFalse(arena.compare(report(10), report(9), pictures=changed)["passed"])
        self.assertFalse(arena.compare(report(10), report(9, heap=500))["passed"])
        self.assertFalse(arena.compare(report(10), report(9, failed={"fling": "crashed"}))["passed"])
        self.assertFalse(arena.compare(report(10), report(9), edited=["tools/arena/arena"])["passed"])

    def test_times_measured_on_a_busy_machine_are_not_judged(self):
        self.assertFalse(arena.compare(report(10), report(8, busy=True))["passed"])
        self.assertEqual(arena.compare(report(10), report(12, busy=True))["worse"], [])

    def test_a_faster_time_has_to_repeat_and_the_smaller_gain_counts(self):
        def again(before, after):
            return arena.compare(report(10), report(8), repeat=(report(before)["benches"], report(after)["benches"]))
        lost = again(10, 10)
        self.assertFalse(lost["passed"])
        self.assertEqual([r["result"] for r in lost["rows"] if r["track"] == "time"], ["once"])
        self.assertIn("not when repeated", arena.markdown(lost))
        self.assertAlmostEqual(again(10, 9)["wins"][0]["gain"], 0.1)
        self.assertAlmostEqual(again(10, 7)["wins"][0]["gain"], 0.2)
        self.assertEqual(again(10, 9)["points"], 50)
        busy = arena.compare(report(10), report(8), repeat=(report(10)["benches"], report(8, busy=True)["benches"]))
        self.assertFalse(busy["passed"])

    def test_fewer_instructions_need_no_repeat(self):
        head = report(10)
        head["benches"]["fling"]["tracks"]["instructions"] = arena.track([90, 90.1, 89.9])
        same = report(10)["benches"]
        self.assertEqual([r["track"] for r in arena.compare(report(10), head, repeat=(same, same))["wins"]], ["instructions"])

    def test_reaching_a_target_wins(self):
        head = report(10)
        head["benches"]["fling"]["tracks"]["commits"] = arena.track([1])
        self.assertEqual([r["track"] for r in arena.compare(report(10), head)["wins"]], ["commits"])

    def test_a_target_that_only_gets_closer_does_not_win(self):
        head = report(10)
        head["benches"]["fling"]["tracks"]["commits"] = arena.track([2])
        self.assertFalse(arena.compare(report(10), head)["passed"])


class SettledMemory(unittest.TestCase):
    def scene(self, leak=0, start=100):
        footprints = [start + leak * frame for frame in range(601)]
        return {"peakMegabytes": max(footprints), "grownMegabytes": footprints[-30] - footprints[0]}

    def layout(self, settled):
        run = {"frameMs": 1, "frameP95Ms": 2, "millijoules": 1, "megaInstructions": 100, "peakMegabytes": 100}
        scenario = {"perRun": [run] * 3, "maxCommitsInFrame": 1, "heapBlocksPerFrame": {"p50": 1}, **({"settled": settled} if settled else {})}
        return {**report(10), "benches": arena.layout_tracks({"scenarios": {"fling": scenario}}, ["fling"], "ca")}

    def desktop(self, settled, **counted):
        def play(command, **_):
            memory = {"settled": settled} if settled else {}
            pathlib.Path(command[command.index("--json") + 1]).write_text(json.dumps({"processMs": 240, "frames": 240, "frameMs": [1] * 240, "peakMegabytes": 100, **memory, **counted}))
            return types.SimpleNamespace(stderr="")
        with patch.dict(arena.os.environ, LOOM_DESKTOP=str(HOME / "arena")), patch.object(arena.subprocess, "run", play):
            return {**report(10), "benches": {"fling": arena.Suite(HOME.parent.parent).desktop("fling", 3)}}

    def test_a_desktop_report_counts_instructions_per_frame_where_the_system_does(self):
        self.assertNotIn("instructions", self.desktop(None)["benches"]["fling"]["tracks"])
        counted = self.desktop(None, megaInstructions=1200)["benches"]["fling"]["tracks"]["instructions"]
        self.assertEqual(counted, arena.track([5.0] * 3))

    def test_a_scene_that_leaks_after_the_measured_frames_fails(self):
        for before, after in ((self.layout([self.scene()] * 3), self.layout([self.scene(0.2)] * 3)), (self.desktop(self.scene()), self.desktop(self.scene(0.2)))):
            result = arena.compare(before, after)
            self.assertEqual([r["track"] for r in result["worse"]], ["settled-memory"])
            self.assertEqual(result["gates"], ["fling grows more after the measured frames: 0 to 114 MB"])
            self.assertIn("`fling` 0 → 114 MB", arena.markdown(result))

    def test_a_leak_is_found_below_a_smaller_peak(self):
        result = arena.compare(self.layout([self.scene(start=200)] * 3), self.layout([self.scene(0.1)] * 3))
        self.assertEqual([r["track"] for r in result["wins"]], ["settled-memory"])
        self.assertFalse(result["passed"])

    def test_a_scene_that_does_not_leak_passes(self):
        for before, after in ((self.layout([self.scene()] * 3), self.layout([self.scene()] * 3)), (self.desktop(self.scene()), self.desktop(self.scene()))):
            result = arena.compare(before, after)
            self.assertEqual((result["worse"], result["gates"]), ([], []))

    def test_stopping_a_leak_wins_the_round(self):
        result = arena.compare(self.layout([self.scene(0.2)] * 3), self.layout([self.scene()] * 3))
        self.assertTrue(result["passed"])
        self.assertEqual([r["track"] for r in result["wins"]], ["settled-memory"])
        self.assertIn("settled-memory", arena.SIDE_BY_SIDE)

    def test_a_base_from_before_the_track_is_still_compared(self):
        result = arena.compare(self.layout(None), self.layout([self.scene(0.2)] * 3))
        self.assertEqual((result["worse"], result["gates"], result["growth"]), ([], [], {}))
        self.assertNotIn("Memory growth", arena.markdown(result))

    def test_growth_in_the_repeat_blocks_the_win(self):
        steady, lower, leaking = self.layout([self.scene(start=200)] * 3), self.layout([self.scene()] * 3), self.layout([self.scene(0.1)] * 3)
        self.assertTrue(arena.compare(steady, lower, repeat=(steady["benches"], lower["benches"]))["passed"])
        result = arena.compare(steady, lower, repeat=(steady["benches"], leaking["benches"]))
        self.assertFalse(result["passed"])
        self.assertEqual(result["growth"], {"fling": [0, 57.1]})

    def test_a_missing_reading_wins_nothing(self):
        empty = {"peakMegabytes": 0, "grownMegabytes": 0}
        for after in (self.layout([empty] * 3), self.layout([self.scene(), self.scene(), empty]), self.layout([self.scene(), self.scene(), None]), self.layout([self.scene()] * 2), self.desktop(empty), self.layout(None)):
            result = arena.compare(self.layout([self.scene()] * 3), after)
            self.assertEqual(result["wins"], [])
            self.assertIn("fling has no memory reading after the measured frames", result["gates"])

    def test_one_missing_reading_spoils_every_turn(self):
        empty = {"peakMegabytes": 0, "grownMegabytes": 0}
        def side(*turns):
            total = {}
            for settled in turns:
                arena.merge(total, self.layout([settled] * 3)["benches"])
            return total
        base = self.layout([self.scene(start=200)] * 3)
        for turns in ((self.scene(), empty), (empty, self.scene()), (self.scene(), None), (None, self.scene())):
            result = arena.compare(base, {**report(10), "benches": side(*turns)})
            self.assertEqual(result["wins"], [])
            self.assertIn("fling has no memory reading after the measured frames", result["gates"])
        faster = self.layout([self.scene()] * 3)
        for bench, value in ((base, 10), (faster, 8)):
            bench["benches"]["fling"]["tracks"]["time"] = arena.track([value] * 3)
        blind = self.layout([empty] * 3)["benches"]
        blind["fling"]["tracks"]["time"] = arena.track([8] * 3)
        slower = self.layout([empty] * 3)["benches"]
        slower["fling"]["tracks"]["time"] = arena.track([10] * 3)
        absent = self.layout(None)["benches"]
        absent["fling"]["tracks"]["time"] = arena.track([10] * 3)
        for turn in ((base["benches"], blind), (slower, blind), (absent, faster["benches"]), (absent, blind)):
            result = arena.compare(base, faster, repeat=turn)
            self.assertFalse(result["passed"])
            self.assertEqual(result["gates"], ["fling has no memory reading after the measured frames"])

    def test_the_code_that_reads_memory_is_part_of_the_bench(self):
        root = HOME.parent.parent
        fixed = arena.Suite(root).config["fixed"]
        self.assertEqual([p for p in fixed if not (root / p).exists()], [])
        self.assertLessEqual({"Benchmarks/LoomLayoutBench/Scenes/ProcessMemory.swift", "Benchmarks/LoomLayoutBench/Scenes/SettledMemory.swift", "Devkit/desktop/Sources/LoomDesktop/Bench.swift"}, set(fixed))

    def test_growth_of_every_turn_counts(self):
        first, second = (self.layout([self.scene(leak)] * 3)["benches"] for leak in (0, 0.2))
        self.assertEqual(len(arena.merge(first, second)["fling"]["growth"]), 6)


class Pictures(unittest.TestCase):
    def test_a_picture_changed_only_if_it_never_matches(self):
        with tempfile.TemporaryDirectory() as name:
            folder = pathlib.Path(name)
            for take, shots in {"base": "ax", "base-2": "bx", "head": "by", "head-2": "cz"}.items():
                (folder / take).mkdir()
                for file, text in zip(("flicker.png", "steady.png"), shots):
                    (folder / take / file).write_text(text)
            result = arena.compare_pictures(folder)
            self.assertEqual((result["changed"], result["missing"], result["unsteady"]), (["steady.png"], [], 1))


class Records(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        self.records = str(self.folder / "records.json")
        self.save("base.json", report(10))
        arena.record(types.SimpleNamespace(records=self.records, reports=[str(self.folder / "base.json")], force=False))

    def save(self, name, value):
        (self.folder / name).write_text(json.dumps(value))
        return str(self.folder / name)

    def entry(self):
        return arena.load(self.records)["benches"]["fling"]["macos-ca"]["time"]

    def win(self, number, before, after, unpaid=False):
        result = self.save("result.json", arena.compare(report(before), report(after), records=arena.load(self.records)))
        arena.win(types.SimpleNamespace(records=self.records, results=[result], pr=number, login="someone", unpaid=unpaid))

    def test_a_win_opens_the_next_round_and_a_revoke_reopens_it(self):
        first = copy.deepcopy(self.entry())
        self.win("a#1", 10, 9)
        self.assertEqual((self.entry()["round"], self.entry()["won"][0]["points"]), (2, 50))
        self.win("a#2", 9, 8.5)
        self.assertEqual((self.entry()["round"], self.entry()["won"][1]["points"]), (3, 62))
        arena.revoke(types.SimpleNamespace(records=self.records, pr="a#2"))
        self.assertEqual(self.entry()["round"], 2)
        arena.revoke(types.SimpleNamespace(records=self.records, pr="a#1"))
        self.assertEqual(self.entry(), first)

    def test_an_unpaid_win_still_moves_the_record(self):
        self.win("a#3", 10, 9, unpaid=True)
        self.assertEqual((self.entry()["won"][0]["points"], self.entry()["median"]), (0, 9))

    def judged(self, before, after, instructions=(100, 100)):
        one, two = report(before), report(after)
        for side, value in zip((one, two), instructions):
            side["benches"]["fling"]["tracks"]["instructions"] = arena.track([value] * 3)
        return arena.compare(one, two, records=arena.load(self.records))

    def test_instructions_must_beat_the_record_itself(self):
        self.assertFalse(self.judged(10, 10, (120, 105))["passed"])
        self.assertEqual([r["track"] for r in self.judged(10, 10, (100, 90))["wins"]], ["instructions"])

    def test_times_are_judged_against_the_base_beside_them(self):
        result = self.judged(20, 18)
        self.assertTrue(result["passed"])
        arena.win(types.SimpleNamespace(records=self.records, results=[self.save("slow.json", result)], pr="a#1", login="someone", unpaid=False))
        self.assertAlmostEqual(self.entry()["median"], 9)

    def test_undoing_a_regression_wins_no_time(self):
        self.assertEqual(self.judged(11, 10, (110, 109))["wins"], [])

    def test_a_result_from_before_the_last_win_is_measured_again(self):
        early = self.save("early.json", self.judged(10, 8))
        self.win("a#1", 10, 9)
        arena.win(types.SimpleNamespace(records=self.records, results=[early], pr="a#2", login="someone", unpaid=False))
        self.assertEqual((self.entry()["round"], len(self.entry()["won"])), (2, 1))

    def test_a_track_that_is_mostly_noise_gets_no_record(self):
        loud = report(10, tracks={"time": arena.track([10, 10, 10]), "memory": arena.track([1, 2, 5])})
        path = str(self.folder / "loud.json.records")
        arena.record(types.SimpleNamespace(records=path, reports=[self.save("loud.json", loud)], force=False))
        self.assertEqual(list(arena.load(path)["benches"]["fling"]["macos-ca"]), ["time"])

    def test_a_track_without_a_record_has_no_rounds(self):
        records = arena.load(self.records)
        del records["benches"]["fling"]["macos-ca"]["time"]
        self.assertFalse(arena.compare(report(10), report(9), records=records)["passed"])

    def test_one_pull_request_wins_a_track_once(self):
        self.win("a#1", 10, 9)
        with self.assertRaises(SystemExit):
            self.win("a#1", 9, 8)


class Table(unittest.TestCase):
    def test_redirected_table_uses_utf8(self):
        with tempfile.TemporaryDirectory() as name:
            records = pathlib.Path(name) / "records.json"
            records.write_text(json.dumps({"benches": {"fling": {"windows": {"commits": {
                "median": 3, "p95": 3, "noise": 0, "round": 1, "won": []
            }}}}}), encoding="utf-8")
            command = [sys.executable, "-B", str(HOME / "arena"), "table", "fling", "--records", str(records)]
            reference = subprocess.run(command, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, capture_output=True, check=True)
            result = subprocess.run(command, env={**os.environ, "PYTHONIOENCODING": "cp1251"}, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
            self.assertEqual(result.stdout, reference.stdout)
            self.assertIn("goal ≤ 1".encode("utf-8"), result.stdout)
            self.assertIn("–".encode("utf-8"), result.stdout)


class Files(unittest.TestCase):
    def test_desktop_duel_rejects_a_shared_executable(self):
        options = types.SimpleNamespace(backend="desktop", base="base", head="head")
        with patch.dict(arena.os.environ, LOOM_DESKTOP="/shared/LoomDesktop"):
            with self.assertRaisesRegex(SystemExit, "one binary"):
                arena.duel(options)

    def test_desktop_duel_rejects_auto_before_running_benches(self):
        args = ["arena", "duel", "--backend", "desktop", "--base", "base", "--head", "head", "--auto", "4"]
        with patch.dict(arena.os.environ, LOOM_DESKTOP=""), patch.object(arena.sys, "argv", args):
            with self.assertRaisesRegex(SystemExit, "instructions.*--auto"):
                arena.main()

    def test_a_screen_can_name_its_scenario(self):
        with tempfile.TemporaryDirectory() as root:
            folder = pathlib.Path(root).resolve() / "packages/A/Sources/A/Loom"
            folder.mkdir(parents=True)
            for name in ("a.one.loom", "a.two.loom", "a.two.test.loom"):
                (folder / name).touch()
            found = arena.Suite(root).screens({"screens": ["a.one@full state", "a.two", "a.gone"]})
            self.assertEqual(found, [f"{folder / 'a.one.loom'}@full state", str(folder / "a.two.loom")])

    def test_screens_skip_the_loom_package(self):
        with tempfile.TemporaryDirectory() as root:
            packages = pathlib.Path(root).resolve() / "packages"
            for package in ("Loom", "LoomChat"):
                folder = packages / package / "Sources/Shared/Loom"
                folder.mkdir(parents=True)
                (folder / f"{package}.loom").touch()
            found = arena.Suite(root).screens({"screens": ["Loom", "LoomChat"]})
            self.assertEqual(found, [str(packages / "LoomChat/Sources/Shared/Loom/LoomChat.loom")])

    def test_every_recorded_bench_exists(self):
        if (HOME / "records.json").exists():
            self.assertLessEqual(set(arena.load(HOME / "records.json")["benches"]), set(arena.load(HOME / "benches.json")["benches"]))


if __name__ == "__main__":
    unittest.main()
