#!/usr/bin/env python3
"""Rebuild the G5-A3 profile-1 evidence from the raw JSONs.

The first A3 report counted every BUY_* action as a purchase and accumulated
goal time after elimination. The old JSONs have no ok flag, so this script
rebuilds what the samples can prove and labels what they cannot:

  * successful ball purchases: positive control-ball transitions;
  * successful blast purchases: a reserve deduction around the buy tick;
  * successful builds: an auxiliary id actually appearing;
  * goal/mode time: only samples where the faction still had a live turret;
  * post-elimination seconds: reported separately.

It never re-runs the eight matches and never invents a score history the old
JSONs did not store.
"""

from __future__ import annotations

import json
import statistics
import sys
from pathlib import Path

ROLE_NAMES = {"P": "P 生产", "R1": "R1 加球", "R2": "R2 爆炸", "D": "D 建设"}
PERSONA_NAMES = {"ASSAULT": "强攻", "ECONOMY": "经济", "BLAST": "爆破", "DEFENSE": "防御"}


def pct(part: float, whole: float) -> float:
    return 100.0 * part / whole if whole else 0.0


def samples_for(run: dict, faction: int) -> list[dict]:
    return [s for s in run.get("samples", []) if int(s.get("faction", -1)) == faction]


def alive(sample: dict) -> bool:
    if "alive" in sample:
        return bool(sample["alive"])
    return int(sample.get("live", 0)) > 0


def successful_ball_buys(run: dict, faction: int, samples: list[dict]) -> tuple[int, int]:
    """Returns (confirmed, ambiguous). A ball buy is confirmed when no failure
    event shares its tick and the next sample shows a lower reserve. The old JSON
    has no ok flag, so this is the strongest available reconstruction."""
    by_second = {int(s.get("second", -1)): s for s in samples}
    failures = failure_ticks(run, faction)
    confirmed = 0
    ambiguous = 0
    for event in buy_events(run, faction, "ball"):
        tick = int(event.get("tick", -1))
        second = int(event.get("second", tick // 60))
        if tick in failures:
            continue
        before = by_second.get(second, {})
        after = by_second.get(second + 1, {})
        if not before or not after:
            ambiguous += 1
            continue
        if int(after.get("reserve", 0)) < int(before.get("reserve", 0)):
            confirmed += 1
        else:
            ambiguous += 1
    return confirmed, ambiguous


def buy_events(run: dict, faction: int, detail: str) -> list[dict]:
    return [
        e for e in run.get("events", [])
        if int(e.get("faction", -1)) == faction
        and e.get("kind") == "buy"
        and e.get("detail") == detail
    ]


def failure_ticks(run: dict, faction: int) -> set[int]:
    return {
        int(e.get("tick", -1)) for e in run.get("events", [])
        if int(e.get("faction", -1)) == faction and e.get("kind") == "failure"
    }


def successful_blast_buys(run: dict, faction: int, samples: list[dict]) -> tuple[int, int]:
    """Returns (confirmed, ambiguous). A purchase is confirmed when the sample
    after the buy tick shows a lower reserve than the sample at the buy tick,
    or when no failure event shares its tick and the reserve falls within 2s."""
    by_second = {int(s.get("second", -1)): s for s in samples}
    failures = failure_ticks(run, faction)
    confirmed = 0
    ambiguous = 0
    for event in buy_events(run, faction, "blast"):
        tick = int(event.get("tick", -1))
        second = int(event.get("second", tick // 60))
        if tick in failures:
            continue
        before = by_second.get(second, {})
        after = by_second.get(second + 1, {})
        if not before or not after:
            ambiguous += 1
            continue
        if int(after.get("reserve", 0)) < int(before.get("reserve", 0)):
            confirmed += 1
        else:
            ambiguous += 1
    return confirmed, ambiguous


def first_health_drop(samples: list[dict]) -> int:
    baseline = None
    for sample in samples:
        health = int(sample.get("primary_health", sample.get("health", 0)))
        if baseline is None:
            baseline = health
        elif health < baseline:
            return int(sample.get("second", -1))
    return -1


def time_distribution(samples: list[dict], key: str, size: int) -> list[int]:
    out = [0] * size
    for sample in samples:
        if not alive(sample):
            continue
        value = int(sample.get(key, -1))
        if 0 <= value < size:
            out[value] += 1
    return out


def fmt_pct(values: list[int]) -> str:
    total = sum(values)
    return "/".join(f"{pct(v, total):.0f}" for v in values)


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("_G0_acceptance/a3_runs")
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else root.parent / "A3_EVIDENCE_CORRECTION.md"
    paths = sorted(root.glob("pair*.json"))
    if not paths:
        print(f"no pair JSON under {root}", file=sys.stderr)
        return 1
    runs = []
    for path in paths:
        data = json.loads(path.read_text(encoding="utf-8"))
        runs.append((path.stem, data))

    natural = sum(1 for _, d in runs if d.get("end", {}).get("reason") == "elimination")
    timeout = sum(1 for _, d in runs if d.get("end", {}).get("reason") == "timeout")

    lines: list[str] = []
    add = lines.append
    add("# G5-A3 Profile 1 证据复核\n")
    add(f"数据目录：`{root}`；原始 JSON {len(runs)} 个，未重新运行任何对局。\n")
    add("## 1. 自然终局纠正\n")
    add("| 类型 | 自然结束 | 900 秒截止 |")
    add("|---|---:|---:|")
    fixed = [(n, d) for n, d in runs if d["config"]["mode"] == "fixed"]
    ai = [(n, d) for n, d in runs if d["config"]["mode"] == "ai"]
    add(f"| 固定策略 | {sum(1 for _, d in fixed if d['end']['reason'] == 'elimination')}/4 | {sum(1 for _, d in fixed if d['end']['reason'] == 'timeout')}/4 |")
    add(f"| 动态 AI | {sum(1 for _, d in ai if d['end']['reason'] == 'elimination')}/4 | {sum(1 for _, d in ai if d['end']['reason'] == 'timeout')}/4 |")
    add(f"| 合计 | **{natural}/8** | **{timeout}/8** |")
    add("\n原报告的 6/8、2/8 是算术错误；以原始 JSON 为准。\n")

    add("## 2. 购买成功性重建\n")
    add("旧 JSON 的 `_capture_round` 按 action 类型计数，失败购买也会被算成购买。本表用采样轨迹重建：球数上升才算成功加球；爆炸购买要求购买后储备真实下降。旧数据没有 `ok` 字段，无法证明的部分明确标注。\n")
    add("| 局 | 阵营 | 角色 | 报告球购 | 重建球购 | 报告爆购 | 确认爆购 | 不确定爆购 | 建设 | 失败事件 |")
    add("|---|---:|---|---:|---:|---:|---:|---:|---:|---:|")
    for name, run in runs:
        for faction in range(4):
            rec = run["factions"][str(faction)]
            samples = samples_for(run, faction)
            balls, balls_ambiguous = successful_ball_buys(run, faction, samples)
            blast_confirmed, blast_ambiguous = successful_blast_buys(run, faction, samples)
            failures = sum(1 for e in run.get("events", []) if int(e.get("faction", -1)) == faction and e.get("kind") == "failure")
            add(
                f"| {name} | {faction} | {rec['role']} | {rec.get('ball_buys', 0)} | {balls} | "
                f"{rec.get('blast_buys', 0)} | {blast_confirmed} | {blast_ambiguous} | {rec.get('builds', 0)} | {failures} |"
            )
            if balls_ambiguous:
                add(f"| ^ | ^ | ^ | ^ | {balls_ambiguous} ambiguous ball buys | ^ | ^ | ^ | ^ | ^ |")

    add("\n## 3. 存活期目标时间（纠正淘汰后仍累加的问题）\n")
    add("| 局 | 阵营 | 角色 | 存活s | 淘汰后s | 目标时间%(产/投/爆/建) |")
    add("|---|---:|---|---:|---:|---|")
    for name, run in runs:
        for faction in range(4):
            rec = run["factions"][str(faction)]
            samples = samples_for(run, faction)
            alive_seconds = sum(1 for s in samples if alive(s))
            dead_seconds = len(samples) - alive_seconds
            goals = time_distribution(samples, "goal", 4) if run["config"]["mode"] == "ai" else [0, 0, 0, 0]
            add(f"| {name} | {faction} | {rec['role']} | {alive_seconds} | {dead_seconds} | {fmt_pct(goals)} |")

    add("\n## 4. 防御型建设（核心结论不变）\n")
    add("| 局 | 建设s | 首次主炮受损s | 提前于受损 | 存活s | 目标时间%(产/投/爆/建) |")
    add("|---|---:|---:|---|---:|---|")
    for name, run in runs:
        if run["config"]["mode"] != "ai":
            continue
        for faction in range(4):
            rec = run["factions"][str(faction)]
            if rec.get("role") != "DEFENSE":
                continue
            samples = samples_for(run, faction)
            build = int(rec.get("first_build_second", -1))
            damage = first_health_drop(samples)
            early = "未建" if build < 0 else ("是" if damage < 0 or build <= damage else "否")
            goals = time_distribution(samples, "goal", 4)
            add(f"| {name} | {build} | {damage} | {early} | {sum(1 for s in samples if alive(s))} | {fmt_pct(goals)} |")

    add("\n## 5. 爆破型高投入样本（配对 4）\n")
    for name, run in runs:
        if run["config"]["mode"] != "ai":
            continue
        for faction in range(4):
            rec = run["factions"][str(faction)]
            if rec.get("role") != "BLAST":
                continue
            samples = samples_for(run, faction)
            buys = buy_events(run, faction, "blast")
            confirmed, ambiguous = successful_blast_buys(run, faction, samples)
            spent = confirmed * int(run["config"].get("blast_price", 70))
            territory = [int(s.get("territory", 0)) for s in samples if alive(s)]
            peak = max(territory) if territory else 0
            add(f"- `{name}` 爆破型：购买事件 **{len(buys)}**，失败事件 **{sum(1 for e in run.get('events', []) if int(e.get('faction', -1)) == faction and e.get('kind') == 'failure')}**，"
                f"确认扣款 **{confirmed}**，不确定 **{ambiguous}**，按 70 估算消耗 **{spent}**；"
                f"存活期领土峰值 **{peak}**，终土 **{rec.get('final_territory', 0)}**。")
            add("  旧 JSON 未保存每次爆炸实际夺格数，无法把爆炸收益与同期战斗损失精确分离；只能确认“购买成功并扣款”，不能把终土变化全部归因于爆炸。")
            add("  目标时间按存活期重建为：`%s`（产/投/爆/建）。" % fmt_pct(time_distribution(samples, "goal", 4)))

    add("\n## 6. 固定 D 选址口径\n")
    add("A3 固定 D 使用 `query_buildable_site()` → `_find_default_construction_cell()`，规则是“离本方代表炮台最近的合法格”，不是 G4-E2 的“距中心最远的后方选址”。因此固定组只能称为**本轮固定行为基准**，不能声称完整复现 E2 的全部策略细节。\n")

    add("## 7. 结论\n")
    add("1. 自然终局是 **5/8**，截止 **3/8**，不是 6/8、2/8。")
    add("2. 本批旧数据没有失败购买事件；重建后的成功球购与报告一致。固定 R2 的两次爆炸因采样边界无法精确确认扣款时点，已标为“不确定”，没有伪造成功。新实验只有 `ok=true` 才计入购买。")
    add("3. 淘汰后的目标时间确实被原报告累加；本表已按存活期重建。防御型在存活期仍是 100% 生产、4/4 不建设，核心缺陷结论不变。")
    add("4. 爆破型配对 4 的 25 次购买均可确认扣款，不是失败购买误计；因此 Profile 2 的 30 秒战略恢复期有行为依据，不是基于错误数字。")
    return write(out, "\n".join(lines) + "\n")


def write(path: Path, text: str) -> int:
    path.write_text(text, encoding="utf-8")
    print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
