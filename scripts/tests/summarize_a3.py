#!/usr/bin/env python3
"""Summarize an A3/A4 paired matrix into a behaviour report.

Usage:
  py -3.12 summarize_a3.py [runs_dir] [output.md] [--strict]

Reads pairN_<mode>_s<seed>_r<rot>.json written by A3MatchRunner.gd. The new
JSONs distinguish successful actions from failures and only count goal time
while the faction was alive. `--strict` additionally requires all four pairs
for every mode present in the directory and rejects duplicate configurations.
"""

from __future__ import annotations

import json
import re
import statistics
import sys
from pathlib import Path

ROLE_NAMES = {"P": "P 生产", "R1": "R1 加球", "R2": "R2 爆炸", "D": "D 建设"}
PERSONA_NAMES = {"ASSAULT": "强攻", "ECONOMY": "经济", "BLAST": "爆破", "DEFENSE": "防御"}
LABEL_RE = re.compile(r"(?:.*_)?pair(\d+)_(fixed|ai)_s(\d+)_r(\d+)$")


def pct(part: float, whole: float) -> float:
    return 100.0 * part / whole if whole else 0.0


def fmt_pct(values: list[int]) -> str:
    total = sum(values)
    return "/".join(f"{pct(v, total):.0f}" for v in values)


def combined_pct(rows: list[dict], key: str, size: int) -> str:
    totals = [0] * size
    for rec in rows:
        for index, value in enumerate(rec.get(key, [0] * size)):
            totals[index] += int(value)
    return fmt_pct(totals)


def load_runs(root: Path, strict: bool) -> dict[int, dict[str, dict]]:
    pairs: dict[int, dict[str, dict]] = {}
    seen: dict[tuple, Path] = {}
    for path in sorted(root.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        label = str(data.get("config", {}).get("label", path.stem))
        match = LABEL_RE.match(label)
        if not match:
            continue
        idx = int(match.group(1))
        mode = str(data["config"]["mode"])
        key = (idx, mode)
        if key in seen:
            raise SystemExit(f"duplicate configuration {key}: {seen[key].name} and {path.name}")
        seen[key] = path
        pairs.setdefault(idx, {})[mode] = data
    if not pairs:
        raise SystemExit(f"no paired JSON files under {root}")
    if strict:
        modes = {mode for modes in pairs.values() for mode in modes}
        for idx in range(1, 5):
            for mode in modes:
                if mode not in pairs.get(idx, {}):
                    raise SystemExit(f"strict: missing pair {idx} mode {mode}")
    return pairs


def first_damage_second(run: dict, faction: int) -> int:
    rec = run["factions"][str(faction)]
    value = int(rec.get("first_damage_second", -1))
    if value >= 0:
        return value
    samples = [s for s in run.get("samples", []) if int(s.get("faction", -1)) == faction]
    baseline = None
    for sample in samples:
        health = int(sample.get("primary_health", sample.get("health", 0)))
        if baseline is None:
            baseline = health
        elif health < baseline:
            return int(sample.get("second", -1))
    return -1


def blast_buy_seconds(run: dict, faction: int) -> list[int]:
    return [
        int(e.get("second", 0)) for e in run.get("events", [])
        if int(e.get("faction", -1)) == faction and e.get("kind") == "buy" and e.get("detail") == "blast"
    ]


def summarize(root: Path, strict: bool) -> str:
    pairs = load_runs(root, strict)
    lines: list[str] = []
    add = lines.append
    modes = sorted({mode for modes in pairs.values() for mode in modes})
    natural = sum(
        1 for modes in pairs.values() for run in modes.values()
        if run.get("end", {}).get("reason") == "elimination"
    )
    timeout = sum(
        1 for modes in pairs.values() for run in modes.values()
        if run.get("end", {}).get("reason") == "timeout"
    )

    add("# G5-A4 四性格自然战争验收报告\n")
    add(f"数据目录：`{root}`\n")
    add("## 1. 配对配置\n")
    add("| 配对 | 种子 | 旋转 | 槽位→阵营 | 模式 | Profile |")
    add("|---|---:|---:|---|---|---:|")
    for idx in sorted(pairs):
        for mode in modes:
            run = pairs[idx].get(mode)
            if run is None:
                continue
            cfg = run["config"]
            mapping = " / ".join(str(f) for f in cfg.get("faction_for_slot", []))
            add(f"| {idx} | {cfg.get('seed')} | {cfg.get('rotation')} | {mapping} | {mode} | {cfg.get('profile', 0)} |")

    add("\n## 2. 对局结果\n")
    add(f"自然终局 **{natural}/{len(pairs) * len(modes)}**，900 秒截止 **{timeout}/{len(pairs) * len(modes)}**。\n")
    add("| 配对 | 控制 | Profile | 结束 | 秒 | 胜者 |")
    add("|---|---|---:|---|---:|---|")
    for idx in sorted(pairs):
        for mode in modes:
            run = pairs[idx].get(mode)
            if run is None:
                continue
            end = run.get("end", {})
            add(f"| {idx} | {'固定' if mode == 'fixed' else '动态 AI'} | {run['config'].get('profile', 0)} | {end.get('reason')} | {end.get('second')} | {end.get('winner_text') or '-'} |")

    add("\n## 3. 配对逐阵营对照\n")
    add("同一配对使用相同种子、旋转与槽位映射。目标时间只统计存活期间。\n")
    add("| 配对 | 模式 | 阵营 | 槽 | 角色 | 终土 | 首购s | 首建s | 首损s | 球/爆/建 | 失败(球/爆/建) | 切换 | 存活s | 目标%(产/投/爆/建) |")
    add("|---|---|---:|---:|---|---:|---:|---:|---:|---|---|---|---:|---|")
    for idx in sorted(pairs):
        for mode in modes:
            run = pairs[idx].get(mode)
            if run is None:
                continue
            mapping = run["config"]["faction_for_slot"]
            for slot, faction in enumerate(mapping):
                rec = run["factions"][str(faction)]
                name = PERSONA_NAMES.get(rec["role"], ROLE_NAMES.get(rec["role"], rec["role"]))
                add(
                    f"| {idx} | {'固定' if mode == 'fixed' else 'AI'} | {faction} | {slot} | {name} | "
                    f"{rec.get('final_territory', 0)} | {rec.get('first_buy_second', -1)} | "
                    f"{rec.get('first_build_second', -1)} | {first_damage_second(run, faction)} | "
                    f"{rec.get('ball_buys', 0)}/{rec.get('blast_buys', 0)}/{rec.get('builds', 0)} | "
                    f"{rec.get('failed_ball_buys', 0)}/{rec.get('failed_blast_buys', 0)}/{rec.get('failed_builds', 0)} | "
                    f"{rec.get('switches', 0)} | {rec.get('alive_seconds', 0)} | {fmt_pct(rec.get('goal_seconds', [0, 0, 0, 0]))} |"
                )

    add("\n## 4. 四性格汇总\n")
    add("| 角色 | 局数 | 终土均值 | 首购均值s | 球购 | 爆购 | 建设 | 爆失败 | 平均切换 | 存活目标%(产/投/爆/建) |")
    add("|---|---:|---:|---:|---:|---:|---:|---:|---:|---|")
    for mode in modes:
        for role_key, role_name in PERSONA_NAMES.items():
            rows = []
            for idx in sorted(pairs):
                run = pairs[idx].get(mode)
                if run is None:
                    continue
                for rec in run["factions"].values():
                    if rec.get("role") == role_key:
                        rows.append(rec)
            if not rows:
                continue
            first_buys = [r.get("first_buy_second", -1) for r in rows if r.get("first_buy_second", -1) >= 0]
            add(
                f"| {role_name} | {len(rows)} | {statistics.mean(r.get('final_territory', 0) for r in rows):.0f} | "
                f"{(statistics.mean(first_buys) if first_buys else -1):.0f} | "
                f"{sum(r.get('ball_buys', 0) for r in rows)} | {sum(r.get('blast_buys', 0) for r in rows)} | "
                f"{sum(r.get('builds', 0) for r in rows)} | {sum(r.get('failed_blast_buys', 0) for r in rows)} | "
                f"{statistics.mean(r.get('switches', 0) for r in rows):.1f} | "
                f"{combined_pct(rows, 'goal_seconds', 4)} |"
            )

    add("\n## 5. 关键行为检查\n")
    add("### 5.1 防御型是否提前建设\n")
    add("| 配对 | 建设s | 首次受损s | 提前于受损 | 建设成功 | 终土 | 目标%(产/投/爆/建) |")
    add("|---|---:|---:|---|---:|---:|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for faction in range(4):
            rec = run["factions"][str(faction)]
            if rec.get("role") != "DEFENSE":
                continue
            build = int(rec.get("first_build_second", -1))
            damage = first_damage_second(run, faction)
            if build < 0:
                early = "未建"
            else:
                early = "是" if damage < 0 or build <= damage else "否"
            add(f"| {idx} | {build} | {damage} | {early} | {rec.get('builds', 0)} | {rec.get('final_territory', 0)} | {fmt_pct(rec.get('goal_seconds', [0, 0, 0, 0]))} |")

    add("\n### 5.2 经济型是否过度投资\n")
    add("| 配对 | 首购s | 成功球购 | 失败球购 | 最大球数 | 最大储备 | 终土 | 目标%(产/投/爆/建) |")
    add("|---|---:|---:|---:|---:|---:|---:|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for rec in run["factions"].values():
            if rec.get("role") == "ECONOMY":
                add(f"| {idx} | {rec.get('first_buy_second', -1)} | {rec.get('ball_buys', 0)} | {rec.get('failed_ball_buys', 0)} | {rec.get('max_balls', 0)} | {rec.get('max_reserve', 0)} | {rec.get('final_territory', 0)} | {fmt_pct(rec.get('goal_seconds', [0, 0, 0, 0]))} |")

    add("\n### 5.3 爆破型恢复期与收益\n")
    add("| 配对 | 成功爆购 | 失败爆购 | 爆炸夺格 | 估算消耗 | 积累轮次 | 最大储备 | 最小间隔s | 恢复期 | 终土 | 目标%(产/投/爆/建) |")
    add("|---|---:|---:|---:|---:|---:|---:|---:|---|---:|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for faction, rec in run["factions"].items():
            if rec.get("role") != "BLAST":
                continue
            seconds = blast_buy_seconds(run, int(faction))
            gaps = [b - a for a, b in zip(seconds, seconds[1:])]
            min_gap = min(gaps) if gaps else "-"
            recovery = "是" if not gaps or min(gaps) >= 30 else "否"
            add(f"| {idx} | {rec.get('blast_buys', 0)} | {rec.get('failed_blast_buys', 0)} | {rec.get('blast_cells', 0)} | {rec.get('blast_spent', 0)} | {rec.get('accumulating', 0)} | {rec.get('max_reserve', 0)} | {min_gap} | {recovery} | {rec.get('final_territory', 0)} | {fmt_pct(rec.get('goal_seconds', [0, 0, 0, 0]))} |")

    add("\n### 5.4 强攻型\n")
    add("| 配对 | 生产时间% | 购买 | 切换 | 终土 |")
    add("|---|---:|---:|---:|---:|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for rec in run["factions"].values():
            if rec.get("role") == "ASSAULT":
                goals = rec.get("goal_seconds", [0, 0, 0, 0])
                add(f"| {idx} | {pct(int(goals[0]), sum(goals)):.0f} | {rec.get('ball_buys', 0) + rec.get('blast_buys', 0) + rec.get('builds', 0)} | {rec.get('switches', 0)} | {rec.get('final_territory', 0)} |")

    add("\n## 6. 性能（毫秒）\n")
    add("| 局 | 规划 mean/p95/max | 提交 mean/p95/max | 选址 mean/p95/max | 爆炸候选 mean/p95/max | 帧墙钟 mean/p95/max | 物理CPU mean/p95/max | 进程CPU mean/p95/max |")
    add("|---|---|---|---|---|---|---|---|")
    for idx in sorted(pairs):
        for mode in modes:
            run = pairs[idx].get(mode)
            if run is None:
                continue
            perf = run.get("perf", {})

            def fmt(key: str) -> str:
                item = perf.get(key, {})
                if not item or int(item.get("count", 0)) == 0:
                    return "-"
                return f"{item['mean_us']/1000:.3f}/{item['p95_us']/1000:.3f}/{item['max_us']/1000:.3f}"

            add(f"| {idx}-{mode} | {fmt('plan')} | {fmt('commit')} | {fmt('site')} | {fmt('blast')} | {fmt('iteration')} | {fmt('physics')} | {fmt('process')} |")

    add("\n### 6.1 AI 建设帧（矩阵为 10× 无头数据；真实窗口见实时探针）\n")
    add("| 配对 | 建设tick | 建设阵营 | 帧墙钟us | 物理CPU us | 进程CPU us | 选址扫描us | 提交us |")
    add("|---|---:|---:|---:|---:|---:|---:|---:|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        frame = run.get("build_frame", {})
        if not frame:
            add(f"| {idx} | - | - | - | - | - | - | - |")
            continue
        add(f"| {idx} | {frame.get('tick')} | {frame.get('faction')} | {frame.get('frame_wall_us')} | {frame.get('physics_cpu_us')} | {frame.get('process_cpu_us')} | {frame.get('site_query_us')} | {frame.get('build_action_us')} |")

    add("\n## 7. 原始数据\n")
    add("每个配对的完整采样、事件、四目标评分、扣款与计时保存在同目录 JSON；日志保存在同名 `.log`。\n")
    return "\n".join(lines) + "\n"


def main() -> int:
    args = [a for a in sys.argv[1:] if a != "--strict"]
    strict = "--strict" in sys.argv
    root = Path(args[0]) if args else Path("_G0_acceptance/a3_runs")
    out = Path(args[1]) if len(args) > 1 else root.parent / "A3_BEHAVIOR_REPORT.md"
    report = summarize(root, strict)
    out.write_text(report, encoding="utf-8")
    print(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
