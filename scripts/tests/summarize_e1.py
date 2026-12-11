#!/usr/bin/env python3
"""Build the G5-E1 off/on industrialization report from the eight JSONs."""

from __future__ import annotations

import json
import re
import statistics
import sys
from pathlib import Path

LABEL_RE = re.compile(r"e1_(off|on)_pair(\d+)_s(\d+)_r(\d+)$")


def load(root: Path) -> dict[int, dict[str, dict]]:
    pairs: dict[int, dict[str, dict]] = {}
    for path in sorted(root.glob("e1_*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        label = str(data.get("config", {}).get("label", path.stem))
        match = LABEL_RE.match(label)
        if not match:
            continue
        idx = int(match.group(2))
        mode = match.group(1)
        if mode in pairs.setdefault(idx, {}):
            raise SystemExit(f"duplicate {idx} {mode}")
        pairs[idx][mode] = data
    return pairs


def samples(run: dict, faction: int, upto: int = 10**9) -> dict[int, dict]:
    return {
        int(s["second"]): s for s in run.get("samples", [])
        if int(s.get("faction", -1)) == faction and int(s.get("second", 0)) <= upto
    }


def pre_event_equal(off: dict, on: dict) -> bool:
    for faction in range(4):
        a = samples(off, faction, 269)
        b = samples(on, faction, 269)
        if sorted(a.keys()) != sorted(b.keys()):
            return False
        for second in a:
            for key in ("territory", "shots", "health", "live", "balls"):
                if int(a[second].get(key, -1)) != int(b[second].get(key, -1)):
                    return False
    return True


def fmt(values: list[int]) -> str:
    return "/".join(str(int(v)) for v in values)


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("_G0_acceptance/e1_runs")
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else root.parent / "E1_INDUSTRIALIZATION_REPORT.md"
    pairs = load(root)
    if sorted(pairs) != [1, 2, 3, 4]:
        raise SystemExit(f"expected pairs 1..4, got {sorted(pairs)}")
    for idx, modes in pairs.items():
        if set(modes) != {"off", "on"}:
            raise SystemExit(f"pair {idx} does not have off/on")
    lines: list[str] = []
    add = lines.append
    add("# G5-E1 全民工业化实验报告\n")
    add(f"数据目录：`{root}`\n")
    add("固定 P/R1/R2/D；40×40；80/70/50；最长 900 秒；260 秒预告、270 秒生效。\n")

    add("## 1. 事件前轨迹一致性\n")
    add("| 配对 | 事件前 1–269 秒逐项一致 |")
    add("|---|---|")
    all_equal = True
    for idx in sorted(pairs):
        equal = pre_event_equal(pairs[idx]["off"], pairs[idx]["on"])
        all_equal = all_equal and equal
        add(f"| {idx} | {'是' if equal else '否'} |")
    add(f"\n结论：{'四对全部一致' if all_equal else '存在不一致，事件前对照无效'}。\n")

    add("## 2. 对局结果\n")
    add("| 配对 | 关闭 | 开启 |")
    add("|---|---|---|")
    for idx in sorted(pairs):
        cells = []
        for mode in ("off", "on"):
            end = pairs[idx][mode]["end"]
            cells.append(f"{end.get('reason')} {end.get('second')}s")
        add(f"| {idx} | {cells[0]} | {cells[1]} |")

    add("\n## 3. 事件生效与到账\n")
    add("| 配对 | 阵营 | 角色 | 生效前球 | 生效后球 | 状态 | 到账tick | 补偿/待发 |")
    add("|---|---:|---|---:|---:|---|---:|---|")
    for idx in sorted(pairs):
        event = pairs[idx]["on"].get("phase_event", {})
        for faction in range(4):
            rec = event.get("factions", {}).get(str(faction), {})
            role = pairs[idx]["on"]["factions"][str(faction)]["role"]
            add(f"| {idx} | {faction} | {role} | {rec.get('ball_before', '-')} | {rec.get('balls_after', '-')} | {rec.get('status', '-')} | {rec.get('delivered_tick', '-')} | {rec.get('pending_after', '-')} |")

    add("\n## 4. 事件后 30/60/120 秒与终局\n")
    add("| 配对 | 阵营 | 角色 | 关闭球 | 开启球 | 关闭领土(271/300/330/390/终) | 开启领土(271/300/330/390/终) |")
    add("|---|---:|---|---:|---:|---|---|")
    for idx in sorted(pairs):
        off = pairs[idx]["off"]
        on = pairs[idx]["on"]
        for faction in range(4):
            a = samples(off, faction)
            b = samples(on, faction)
            role = off["factions"][str(faction)]["role"]
            off_terr = [int(a.get(sec, {}).get("territory", 0)) for sec in (271, 300, 330, 390)]
            on_terr = [int(b.get(sec, {}).get("territory", 0)) for sec in (271, 300, 330, 390)]
            off_terr.append(int(off["factions"][str(faction)].get("final_territory", 0)))
            on_terr.append(int(on["factions"][str(faction)].get("final_territory", 0)))
            add(f"| {idx} | {faction} | {role} | {a.get(271, {}).get('balls', '-')} | {b.get(271, {}).get('balls', '-')} | {fmt(off_terr)} | {fmt(on_terr)} |")

    add("\n## 5. 生产、落门与锁仓\n")
    add("| 配对 | 阵营 | 角色 | 关闭 左/右门 | 开启 左/右门 | 关闭锁仓% | 开启锁仓% | 关闭发射 | 开启发射 | 关闭峰值弹 | 开启峰值弹 |")
    add("|---|---:|---|---|---|---:|---:|---:|---:|---:|---:|")
    for idx in sorted(pairs):
        off = pairs[idx]["off"]
        on = pairs[idx]["on"]
        for faction in range(4):
            ro = off["factions"][str(faction)]
            rn = on["factions"][str(faction)]
            role = ro["role"]
            def gate_split(rec: dict) -> str:
                gates = rec.get("gates", {})
                left = sum(int(gates.get(k, 0)) for k in ("multiplier", "multiplier_fallback", "reserve", "reserve_legacy", "materials"))
                right = int(gates.get("launch", 0))
                return f"{left}/{right}"
            def lock_pct(rec: dict) -> str:
                alive = int(rec.get("alive_seconds", 0))
                return f"{100.0 * int(rec.get('locked_seconds', 0)) / alive:.0f}" if alive else "-"
            add(f"| {idx} | {faction} | {role} | {gate_split(ro)} | {gate_split(rn)} | {lock_pct(ro)} | {lock_pct(rn)} | {ro.get('final_shots', 0)} | {rn.get('final_shots', 0)} | {ro.get('max_active_bullets', 0)} | {rn.get('max_active_bullets', 0)} |")

    add("\n## 6. 终局汇总\n")
    add("| 组 | 自然终局 | 截止 | 领先方终土均值 | 最大球均值 | 首购均值s | 建设总数 |")
    add("|---|---:|---:|---:|---:|---:|---:|")
    for mode in ("off", "on"):
        runs = [pairs[idx][mode] for idx in sorted(pairs)]
        natural = sum(1 for r in runs if r["end"]["reason"] == "elimination")
        timeout = 4 - natural
        territories = [max(int(r["factions"][str(f)]["final_territory"]) for f in range(4)) for r in runs]
        max_balls = [statistics.mean(int(r["factions"][str(f)]["max_balls"]) for f in range(4)) for r in runs]
        firsts = [
            int(rec["first_buy_second"]) for r in runs for rec in r["factions"].values()
            if int(rec.get("first_buy_second", -1)) >= 0
        ]
        builds = sum(int(rec.get("builds", 0)) for r in runs for rec in r["factions"].values())
        add(f"| {'无事件' if mode == 'off' else '270s 工业化'} | {natural}/4 | {timeout}/4 | {statistics.mean(territories):.0f} | {statistics.mean(max_balls):.2f} | {statistics.mean(firsts) if firsts else -1:.0f} | {builds} |")

    add("\n## 7. 说明\n")
    add("- 事件前四对全部一致时，后段差异才可归因于事件；若不一致，报告不据此下结论。")
    add("- 控制球增加不必然按比例提高产量；本报告只记录实际球数、发射、领土与终局。")
    add("- 不预设经济型必然变弱或战争必然缩短；四局样本不做统计显著性。")
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
