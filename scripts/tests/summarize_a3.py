#!/usr/bin/env python3
"""Summarize the G5-A3 eight-match matrix into a behaviour report.

Usage:
  py -3.12 scripts/tests/summarize_a3.py [a3_runs_dir] [output.md]

Reads pairN_fixed_*.json and pairN_ai_*.json written by A3MatchRunner.gd.
No third-party dependencies.
"""

from __future__ import annotations

import json
import statistics
import sys
from pathlib import Path

ROLE_NAMES = {"P": "P 生产", "R1": "R1 加球", "R2": "R2 爆炸", "D": "D 建设"}
PERSONA_NAMES = {"ASSAULT": "强攻", "ECONOMY": "经济", "BLAST": "爆破", "DEFENSE": "防御"}
GOALS = ["生产", "投资加球", "准备爆炸", "建设炮台"]
MODES = ["生产", "储备", "建设"]


def load_runs(root: Path) -> dict[int, dict[str, dict]]:
    pairs: dict[int, dict[str, dict]] = {}
    for path in sorted(root.glob("pair*_*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            print(f"skip {path.name}: {exc}", file=sys.stderr)
            continue
        label = data.get("config", {}).get("label", path.stem)
        if not label.startswith("pair"):
            continue
        idx = int(label[4:5])
        mode = data["config"]["mode"]
        pairs.setdefault(idx, {})[mode] = data
    return pairs


def pct(part: float, whole: float) -> float:
    return 100.0 * part / whole if whole else 0.0


def mode_pct(rec: dict) -> str:
    secs = rec.get("mode_seconds", [0, 0, 0])
    total = sum(secs)
    return "/".join(f"{pct(v, total):.0f}" for v in secs)


def goal_pct(rec: dict) -> str:
    secs = rec.get("goal_seconds", [0, 0, 0, 0])
    total = sum(secs)
    return "/".join(f"{pct(v, total):.0f}" for v in secs)


def combined_pct(rows: list[dict], key: str, size: int) -> str:
    totals = [0] * size
    for rec in rows:
        for index, value in enumerate(rec.get(key, [0] * size)):
            totals[index] += int(value)
    whole = sum(totals)
    return "/".join(f"{pct(v, whole):.0f}" for v in totals)


def first_damage_second(run: dict, faction: int) -> int:
    samples = [s for s in run.get("samples", []) if int(s.get("faction", -1)) == faction]
    if not samples:
        return -1
    baseline = int(samples[0].get("health", 0))
    for sample in samples:
        if int(sample.get("health", 0)) < baseline or int(sample.get("live", 1)) < 1:
            return int(sample.get("second", -1))
    return -1


def summarize(root: Path) -> str:
    pairs = load_runs(root)
    if not pairs:
        return f"no pair JSON files under {root}\n"
    lines: list[str] = []
    add = lines.append

    add("# G5-A3 四性格自然战争验收报告\n")
    add(f"数据目录：`{root}`\n")
    add("## 1. 配对配置\n")
    add("| 配对 | 种子 | 旋转 | 槽位→阵营 | 固定 | 动态 |")
    add("|---|---:|---:|---|---|---|")
    slot_names = ["P/R1/R2/D", "强攻/经济/爆破/防御"]
    for idx in sorted(pairs):
        modes = pairs[idx]
        run = modes.get("fixed") or modes.get("ai")
        if run is None:
            continue
        cfg = run["config"]
        mapping = " / ".join(str(f) for f in cfg.get("faction_for_slot", []))
        add(f"| {idx} | {cfg.get('seed')} | {cfg.get('rotation')} | {mapping} | {slot_names[0]} | {slot_names[1]} |")

    add("\n## 2. 对局结果\n")
    add("| 配对 | 控制 | 结束 | 秒 | 胜者 |")
    add("|---|---|---|---:|---|")
    for idx in sorted(pairs):
        for mode in ("fixed", "ai"):
            run = pairs[idx].get(mode)
            if run is None:
                continue
            end = run.get("end", {})
            add(f"| {idx} | {'固定' if mode == 'fixed' else '动态 AI'} | {end.get('reason')} | {end.get('second')} | {end.get('winner_text') or '-'} |")

    add("\n## 3. 配对逐阵营对照\n")
    add("每对使用相同种子、旋转与槽位映射；同一阵营在固定局与 AI 局中位置相同。\n")
    add("| 配对 | 阵营 | 槽 | 固定角色 | 固定终土 | 固定首购s | 固定球/爆/建 | 固定模式%(产/储/建) | AI角色 | AI终土 | AI首购s | AI球/爆/建 | AI切换/失败 | AI目标%(产/投/爆/建) |")
    add("|---|---:|---:|---|---:|---:|---|---|---|---:|---:|---|---|---|")
    for idx in sorted(pairs):
        fixed = pairs[idx].get("fixed")
        ai = pairs[idx].get("ai")
        if fixed is None or ai is None:
            continue
        for slot in range(4):
            faction = int(fixed["config"]["faction_for_slot"][slot])
            fr = fixed["factions"][str(faction)]
            ar = ai["factions"][str(faction)]
            add(
                f"| {idx} | {faction} | {slot} | {ROLE_NAMES.get(fr['role'], fr['role'])} | "
                f"{fr.get('final_territory', 0)} | {fr.get('first_buy_second', -1)} | "
                f"{fr.get('ball_buys', 0)}/{fr.get('blast_buys', 0)}/{fr.get('builds', 0)} | {mode_pct(fr)} | "
                f"{PERSONA_NAMES.get(ar['role'], ar['role'])} | {ar.get('final_territory', 0)} | "
                f"{ar.get('first_buy_second', -1)} | {ar.get('ball_buys', 0)}/{ar.get('blast_buys', 0)}/{ar.get('builds', 0)} | "
                f"{ar.get('switches', 0)}/{ar.get('failures', 0)} | {goal_pct(ar)} |"
            )

    add("\n## 4. 四性格 / 四固定策略汇总（跨四个位置）\n")
    add("| 角色 | 局数 | 终土均值 | 首购均值s | 球购 | 爆购 | 建设 | 目标时间% 或 模式时间% | 平均切换 | 平均失败 |")
    add("|---|---:|---:|---:|---:|---:|---:|---|---:|---:|")
    for mode, roles in (("ai", PERSONA_NAMES), ("fixed", ROLE_NAMES)):
        for role_key, role_name in roles.items():
            rows = []
            for idx in sorted(pairs):
                run = pairs[idx].get(mode)
                if run is None:
                    continue
                for faction_rec in run["factions"].values():
                    if faction_rec.get("role") == role_key:
                        rows.append(faction_rec)
            if not rows:
                continue
            first_buys = [r.get("first_buy_second", -1) for r in rows if r.get("first_buy_second", -1) >= 0]
            add(
                f"| {role_name} | {len(rows)} | {statistics.mean(r.get('final_territory', 0) for r in rows):.0f} | "
                f"{(statistics.mean(first_buys) if first_buys else -1):.0f} | "
                f"{sum(r.get('ball_buys', 0) for r in rows)} | {sum(r.get('blast_buys', 0) for r in rows)} | "
                f"{sum(r.get('builds', 0) for r in rows)} | "
                f"{combined_pct(rows, 'goal_seconds' if mode == 'ai' else 'mode_seconds', 4 if mode == 'ai' else 3)} | "
                f"{statistics.mean(r.get('switches', 0) for r in rows):.1f} | "
                f"{statistics.mean(r.get('failures', 0) for r in rows):.1f} |"
            )

    add("\n## 5. 四类行为检查\n")
    add("### 5.1 经济型是否过度投资\n")
    add("| 配对 | 首购s | 球购 | 最大球数 | 最大储备 | 终土 | 目标时间%(产/投/爆/建) |")
    add("|---|---:|---:|---:|---:|---:|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for rec in run["factions"].values():
            if rec.get("role") == "ECONOMY":
                add(f"| {idx} | {rec.get('first_buy_second', -1)} | {rec.get('ball_buys', 0)} | {rec.get('max_balls', 0)} | {rec.get('max_reserve', 0)} | {rec.get('final_territory', 0)} | {goal_pct(rec)} |")

    add("\n### 5.2 爆破型是否长期积累而无收益\n")
    add("| 配对 | 爆购 | 积累轮次 | 最大储备 | 终土 | 目标时间%(产/投/爆/建) |")
    add("|---|---:|---:|---:|---:|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        for rec in run["factions"].values():
            if rec.get("role") == "BLAST":
                add(f"| {idx} | {rec.get('blast_buys', 0)} | {rec.get('accumulating', 0)} | {rec.get('max_reserve', 0)} | {rec.get('final_territory', 0)} | {goal_pct(rec)} |")

    add("\n### 5.3 防御型是否提前建设\n")
    add("| 配对 | 建设s | 首次受损s | 提前于受损 | 终土 | 目标时间%(产/投/爆/建) |")
    add("|---|---:|---:|---|---:|---|")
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
            if build < 0 and damage < 0:
                early = "未建/未受损"
            elif build < 0:
                early = "未建"
            else:
                early = "是" if damage < 0 or build <= damage else "否"
            add(f"| {idx} | {build} | {damage} | {early} | {rec.get('final_territory', 0)} | {goal_pct(rec)} |")

    add("\n### 5.4 四性格目标时间分布\n")
    add("| 配对 | 强攻%(产/投/爆/建) | 经济%(产/投/爆/建) | 爆破%(产/投/爆/建) | 防御%(产/投/爆/建) |")
    add("|---|---|---|---|---|")
    for idx in sorted(pairs):
        run = pairs[idx].get("ai")
        if run is None:
            continue
        cells = {}
        for rec in run["factions"].values():
            cells[rec.get("role")] = goal_pct(rec)
        add(f"| {idx} | {cells.get('ASSAULT','-')} | {cells.get('ECONOMY','-')} | {cells.get('BLAST','-')} | {cells.get('DEFENSE','-')} |")

    add("\n## 6. 性能（毫秒，1 秒决策 / 一次建设扫描）\n")
    add("| 局 | 规划 mean/p95/max | 提交 mean/p95/max | 选址 mean/p95/max | 爆炸候选 mean/p95/max | 物理帧 mean/p95/max |")
    add("|---|---|---|---|---|---|")
    for idx in sorted(pairs):
        for mode in ("fixed", "ai"):
            run = pairs[idx].get(mode)
            if run is None:
                continue
            perf = run.get("perf", {})

            def fmt(key: str) -> str:
                item = perf.get(key, {})
                if not item or int(item.get("count", 0)) == 0:
                    return "-"
                return f"{item['mean_us']/1000:.3f}/{item['p95_us']/1000:.3f}/{item['max_us']/1000:.3f}"

            add(f"| {idx}-{mode} | {fmt('plan')} | {fmt('commit')} | {fmt('site')} | {fmt('blast')} | {fmt('physics')} |")

    add("\n## 7. 原始数据\n")
    add("每个配对的完整采样、事件、评分和计时保存在同目录的 JSON；日志保存在同名 `.log`。\n")
    return "\n".join(lines) + "\n"


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("_G0_acceptance/a3_runs")
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else root.parent / "A3_BEHAVIOR_REPORT.md"
    report = summarize(root)
    out.write_text(report, encoding="utf-8")
    print(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
