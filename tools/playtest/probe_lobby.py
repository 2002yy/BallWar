"""Windows loopback acceptance with two copies of the packaged lobby. Fresh private folder only."""
import argparse
import json
from pathlib import Path
import subprocess
import time


def run(exe, root, offline, rematch=False):
    root.mkdir()
    a, b = root / "owner", root / "guest"
    procs = []

    def wait(fn, seconds=45):
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            if any(p.poll() is not None for p in procs):
                raise RuntimeError("lobby exited")
            try:
                value = fn()
                if value:
                    return value
            except (FileNotFoundError, PermissionError, json.JSONDecodeError):
                pass
            time.sleep(.12)
        raise TimeoutError(fn.__code__.co_firstlineno)

    def state(d):
        return json.loads((d / "state.json").read_bytes())

    def window(d, name):
        return next(d.glob("*/window-*/" + name), None)

    try:
        for folder, side in ((a, "loop"), (b, "guest")):
            procs.append(subprocess.Popen([exe, "--test", side, "--folder", folder,
                                           "--seed", "1797259265237"], creationflags=subprocess.CREATE_NO_WINDOW))
            wait(folder.exists)
            (folder / "pact-test").touch()
        first = wait(lambda: state(a)["code"])
        wait(lambda: (a / "waiting.png").exists())
        (a / "rotate").touch()
        code = wait(lambda: state(a)["code"] if state(a)["code"] != first else "")
        assert code.startswith("BW4-")
        (b / "paste").write_text(code, encoding="ascii")
        for phase in ("impact", "betray-impact", "total"):
            wait(lambda: all(window(d, phase + ".json") for d in (a, b)), 90)
            views = [json.loads(window(d, phase + ".json").read_bytes()) for d in (a, b)]
            assert [v[1] for v in views] == [0, 2] and views[0][2] == views[1][2]
            print(phase, [v[0] for v in views], flush=True)
        if offline:
            window(b, "total.json").with_name("stop").touch()
            wait(lambda: state(b)["page"] == "resume" and "离线" in state(a)["message"])
            print("guest left before verdict", flush=True)
        result = wait(lambda: next(a.glob("*/result.json"), None), 540)
        if offline:
            (b / "resume").touch()
        board = json.loads(result.read_bytes())
        assert board["finished"] and len(board["seats"]) == 7 and board["winners"]
        assert all(row["role"] != "未明" for row in board["seats"])
        assert "mail" not in board and "private" not in board
        for seat, d in ((0, a), (2, b)):
            wait(lambda: window(d, "end-return.png") and (d / "finished.png").exists(), 35)
            receipt = json.loads(window(d, "settlement.json").read_bytes())
            assert receipt["seat"] == seat and receipt["role"] == board["seats"][seat]["role"]
            assert all(receipt[k] == board[k] for k in ("result", "tick", "winners"))
            assert receipt["outcome"] == ("胜利" if seat in board["winners"] else "落败")
            assert state(d)["page"] == "finished"
            for tag in ("end", "end-report", "end-archive", "end-return"):
                assert window(d, tag + ".png").stat().st_size > 0
            print(receipt, flush=True)
        events = [json.loads(line) for line in result.with_name("events.jsonl").read_bytes().splitlines()]
        assert sum(e["event"] == "finished" for e in events) == 1
        if offline:
            assert any(e["event"] == "final_replay" and e["seat"] == 2 for e in events)
        assert window(a, "timeline.png") and window(b, "timeline.png")
        assert board["timeline"][-1][1] == board["result"]
        if rematch:
            (a / "rematch").touch()
            wait(lambda: state(a)["page"]=="waiting" and state(a)["code"] not in ("", first, code))
            (b / "rematch").touch()
            wait(lambda: all(state(d)["page"]=="playing" and state(d)["message"]=="战斗进行中" for d in (a,b)), 45)
            assert result.with_name("stop").exists()
            print("same seats rejoined new game with no manual code", flush=True)
        else:
            for d in (a, b):
                (d / "next-game").touch()
            wait(lambda: state(b)["page"] == "home" and state(a)["page"] == "waiting")
            assert state(a)["code"] not in ("", first, code)
            assert result.with_name("stop").exists()
            print("fresh room, guest home", flush=True)
    finally:
        for folder in (a, b):
            if folder.exists():
                (folder / "stop").touch()
        for p in procs:
            p.wait(timeout=20)
    verify_logs(root)


def verify_logs(root):
    logs = list(root.rglob("engine.log"))
    assert len(logs) >= 5
    for log in logs:
        assert "ERROR" not in log.read_text(encoding="utf-8"), log
    print("PASS")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("exe", type=Path)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--offline-end", action="store_true")
    parser.add_argument("--rematch", action="store_true")
    args = parser.parse_args()
    run(args.exe.resolve(strict=True), args.folder.resolve(), args.offline_end, args.rematch)
