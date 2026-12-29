"""Run with python -m unittest discover -s tools/playtest -p test_council.py."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from council import approve, continue_match, plan, publish, read, standing


class TestCouncil(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.host = {"public": {"tick": 600, "gates": [-1, 1, -1]}, "impacts": [],
                     "options": {"0": {"focus": [-1], "say": [-1]},
                                 "1": {"focus": [-1, 0, 8, 9], "say": [-1, 7]}}}
        publish(self.root / "r00-host.json", self.host)

    def test_commit_once(self):
        approve(self.root, 0, ["1:9:7", "0:-1:-1"])
        with self.assertRaises(FileExistsError):
            approve(self.root, 0, ["0:-1:-1", "1:0:7"])
        self.assertEqual(read(self.root / "r00-orders.json"),
                         {"tick": 600, "orders": {"0": [-1, -1], "1": [9, 7]}})

    def test_reject_entire_batch(self):
        for lines in [["0:-1:-1"], ["0:-1:-1", "0:-1:-1"], ["0:-1:-1", "2:9:7"],
                      ["0:-1:7", "1:9:7"], ["0:1:-1", "1:9:7"], ["0:-1:-1", "1:1:7"],
                      ["0:-1:-1", "1:0:execute()"]]:
            with self.subTest(lines=lines), self.assertRaises(ValueError):
                approve(self.root, 0, lines)
            self.assertFalse((self.root / "r00-orders.json").exists())

    def test_priority_skips_cooldown_and_owned_gate(self):
        prefs = plan([0, 1], ["0:1", "1:8,9,0"])
        self.assertEqual(standing(self.host, prefs), ["0:-1:-1", "1:9:-1"])
        for bad in [["0:1", "1:1"], ["0:1", "1:8,8"], ["0:1", "1:10"], ["0:1"]]:
            with self.assertRaises(ValueError):
                plan([0, 1], bad)

    def test_replay_rejects_private_drift(self):
        source = self.root / "old"
        source.mkdir()
        publish(source / "end.json", {"status": "ended", "turns": 1})
        publish(source / "r00-host.json", self.host)
        for path in (source, self.root):
            publish(path / "session.json", {"seed": 1, "pack_sha256": "same", "seats": [0, 1], "rounds": 1})
            publish(path / "r00-seat0.json", {"seat": 0, "role": "lord"})
            publish(path / "r00-seat1.json", {"seat": 1, "role": "guard" if path == source else "rebel"})
        with self.assertRaisesRegex(ValueError, "divergence"):
            continue_match(self.root, source, [], through=1)
        self.assertFalse((self.root / "r00-orders.json").exists())


if __name__ == "__main__":
    unittest.main()
