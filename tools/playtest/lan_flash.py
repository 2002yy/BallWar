"""Opt-in numerical adviser. Never send files, logs, free text or private decks."""
import asyncio
import json
import re
import subprocess
from pathlib import Path

HELPER = Path.home() / ".agent-rules/scripts/Invoke-GoFlash.ps1"
MODEL = "opencode-go/deepseek-v4.1-flash"
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def preflight():
    command = "& '" + str(HELPER).replace("'", "''") + "' -CheckOnly | ConvertTo-Json -Compress"
    result = subprocess.run(["pwsh", "-NoProfile", "-Command", command],
        check=True, timeout=35, capture_output=True, creationflags=HIDDEN)
    report = json.loads(result.stdout)
    if report["Model"] != MODEL:
        raise ValueError("unexpected provider")
    print("Subscription checked:", report["Resolved"], flush=True)


def brief(view):
    goal = {"禁卫": "保0，击败三名叛军", "叛军": "攻破0", "野心家": "0被击破时活着且占两门"}[view["role"]]
    board = view["public"]
    rows = []
    for r in board["seats"]:
        line = f"{int(r['id'])}血{int(r['health'])}"
        if r["last"] >= 0:
            line += f"上次打{int(r['last'])}"
        if r["call"]:
            line += "护驾" if r["statement"] == 7 else f"讨伐{int(r['statement'])}"
        rows.append(line)
    gates = ["中立" if f == -1 else str(int(f)) + "号" for f in board["gates"]]
    choices = [int(i) for i in view["options"]["focus"] if i >= 0]
    return (f"限时速选，凭直觉决定。七方隐藏身份游戏，0君主，1至6顺时针：2禁卫，3叛军，1野心家。"
            f"第{int(board['tick'])//60}秒，{'，'.join(rows)}。7在1和2之间，8在3和4之间，9在5和6之间。"
            f"这三门依次由{'、'.join(gates)}控制。你是{int(view['seat'])}号，目标{goal}。"
            f"从{choices}中点一个目标集火。严格只输出一位数字，不解释。")


async def decide(view):
    command = ("$ErrorActionPreference='Stop'; [Console]::InputEncoding=[Text.Encoding]::UTF8; "
               "$q = [Console]::In.ReadToEnd(); $r = & '" + str(HELPER).replace("'", "''") + "' -Brief $q -MaxTokens 3072; "
               "[Console]::Write($r.Answer)")
    proc = await asyncio.create_subprocess_exec("pwsh", "-NoProfile", "-Command", command,
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
        creationflags=HIDDEN)
    try:
        out, err = await asyncio.wait_for(proc.communicate(brief(view).encode()), 44)
        if proc.returncode:
            raise ValueError("incomplete" if b"Incomplete Go response" in err else "provider")
        if not re.fullmatch(rb"[0-9]", out.strip()):
            raise ValueError("invalid_format")
        return int(out)
    finally:
        if proc.returncode is None:
            proc.kill()
            await proc.wait()
