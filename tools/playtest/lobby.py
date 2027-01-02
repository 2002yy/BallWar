"""Local controller for the native Royal Court lobby. No network until create/join."""
import argparse
import asyncio
from copy import copy
import hashlib
import json
import os
from pathlib import Path
import socket
import sys
import uuid

import invite
import lan


def addresses():
    try:
        hosts = socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET)
    except OSError:
        hosts = []
    found = []
    for info in hosts:
        try:
            ip = lan.address(info[4][0])
        except ValueError:
            continue
        if ip != "127.0.0.1" and ip not in found:
            found.append(ip)
    return found + ["127.0.0.1"]


class Lobby:
    def __init__(self, args):
        self.args = args
        self.previous = None
        self.host = None
        self.job = None
        self.window = None
        self.game = None
        self.ticket = None
        self.status = {}
        self.ips = addresses()
        self.notice = ""
        self.local = None

    def show(self, page, message="", code=""):
        state = dict(page=page, message=message, code=code, ips=self.ips, owner=self.host is not None,
                     version=lan.VERSION, address=self.game.bind if self.host else "",
                     demo=bool(self.host and self.game.action == "demo"))
        if state != self.status:
            tmp = self.args.folder / "state.tmp"
            tmp.write_bytes(lan.encode(state))
            try:
                tmp.replace(self.args.folder / "state.json")
            except PermissionError:
                return
            self.status = state

    def start_window(self):
        if self.window and self.window.poll() is None:
            return
        client = copy(self.game)
        client.folder = self.game.folder / ("window-" + uuid.uuid4().hex[:8])
        client.folder.mkdir()
        env = dict(BW_TICKET=self.ticket.as_posix(), BW_CLOSE=(client.folder / "close").as_posix(),
                   BW_STATUS=(client.folder / "connection").as_posix())
        if self.args.test:
            env["BW_PROBE"] = client.folder.as_posix()
        self.local = client.folder
        self.window = lan.launch(client, "lan_client.gd", env, True)

    async def retire(self):
        if self.previous:
            room, task = self.previous
            self.previous = None
            room.rematch_code = ""
            (room.args.folder / "stop").touch()
            await asyncio.gather(task, return_exceptions=True)

    async def close(self):
        await self.retire()
        if self.local:
            (self.local / "close").touch()
        if self.game:
            (self.game.folder / "stop").touch()
        if self.job:
            try:
                await self.job
            except (RuntimeError, OSError, ValueError):
                pass
        self.host = self.job = self.window = self.game = self.ticket = self.local = None
        self.show("home", self.notice)
        self.notice = ""

    async def command(self, request):
        cmd = request.get("action")
        if cmd == "rematch" and self.status.get("page") == "finished":
            if self.host and self.game.action == "room":
                if self.job.done():
                    self.show("finished", "再战时限已过，请用新邀请码")
                    return
                await self.retire()
                self.previous = (self.host, self.job)
                if self.local:
                    (self.local / "close").touch()
                bind = self.game.bind
                self.host = self.game = self.ticket = self.local = self.window = self.job = None
                await self.command({"action":"host", "ip":bind})
            elif not self.host and self.ticket:
                try:
                    code = await invite.rematch(lan.read(self.ticket))
                except (OSError, ValueError, KeyError):
                    self.show("finished", "原房已关闭，请使用新邀请码")
                    return
                if not code:
                    self.show("finished", "等房主点击原席再战后再试")
                    return
                await self.close()
                await self.command({"action":"join", "code":code})
            return
        if cmd == "again" and self.host and self.status.get("page") == "finished":
            request = {"action": "demo" if self.game.action == "demo" else "host", "ip": self.game.bind}
            await self.close()
            cmd = request["action"]
        if cmd == "refresh" and self.host and self.host.admission:
            await self.retire()
            self.host.reissue()
            return
        if cmd == "leave":
            await self.close()
            return
        if cmd == "resume" and self.ticket and self.status.get("page") == "resume":
            self.start_window()
            return
        if self.game or cmd not in ("host", "join", "demo"):
            return
        self.game = copy(self.args)
        self.game.folder = self.args.folder / uuid.uuid4().hex[:12]
        self.game.folder.mkdir()
        if cmd == "join":
            self.show("busy", "正在验证房间与游戏版本…")
            try:
                ticket = await invite.join(request["code"], self.args.digest)
            except (ValueError, OSError, KeyError) as exc:
                self.notice = (str(exc) if type(exc) is ValueError and str(exc).startswith(("请", "房间", "双方", "邀请码"))
                               else "连接失败，请检查房主是否在线、双方是否在同一局域网")
                await self.close()
                return
            self.ticket = self.game.folder / "guest.json"
            lan.publish(self.ticket, ticket)
            self.start_window()
        else:
            ip = "127.0.0.1" if cmd == "demo" else request.get("ip")
            if ip not in self.ips:
                self.notice = "地址不可用，请检查网络"
                await self.close()
                return
            self.show("busy", "正在布置七方王城…")
            self.game.bind = ip
            self.game.action = "demo" if cmd == "demo" else "room"
            self.host = lan.Room(self.game)
            self.job = asyncio.create_task(self.host.run())

    async def update(self):
        if not self.game:
            return
        final = self.host and self.host.frame and self.host.frame["public"]["finished"]
        if final and (self.game.action == "demo" or self.job.done()):
            if self.status.get("page") != "finished":
                self.show("finished", self.host.frame["public"]["result"])
            return
        if self.job and self.job.done():
            if self.job.exception():
                self.notice = "房间未能正常运行，请检查网络或重新创建"
            await self.close()
            return
        if self.host:
            if not self.host.frame:
                return
            if self.game.action == "demo":
                self.show("playing", "本机双窗口练习中")
                return
            if self.previous:
                room, task = self.previous
                if task.done() or self.host.admission.claimed:
                    await self.retire()
                else:
                    room.rematch_code = self.host.admission.code
            if self.host.admission.claimed and 2 not in self.host.joined:
                self.show("waiting", "好友正在连接，重发将作废旧票")
                return
            if not self.host.admission.claimed:
                self.show("waiting", "仅本机可加入" if self.game.bind=="127.0.0.1" else "等待好友加入",
                          self.host.admission.code)
                return
            if not self.ticket:
                self.ticket = self.game.folder / "seat0.json"
                self.start_window()
        if self.window:
            state = self.local / "connection"
            try:
                value = state.read_text(encoding="utf-8") if state.exists() else ""
            except PermissionError:
                return
            if value == "finished" and self.status.get("page") == "finished":
                return
            if value == "finished":
                try:
                    receipt = lan.read(self.local / "settlement.json")
                    text = f"{receipt['name']} · {receipt['outcome']}    {receipt['result']}"
                except (OSError, ValueError, KeyError):
                    text = "本局已结束"
                self.show("finished", text)
            elif value in ("closed", "incompatible"):
                self.show("closed", "房主已关闭房间" if value == "closed" else "双方版本不一致，请使用同版完整包")
            elif final and self.window.poll() is not None:
                self.show("resume", "战斗已结束，立即重进可查看结算。")
            elif value == "timeout":
                if self.window.poll() is None:
                    self.show("playing", "主机无回应。关闭战场后可重试或离开。")
                else:
                    self.show("resume", "先确认房主仍在线，再尝试重新进入。")
            elif self.window.poll() is not None:
                self.show("resume", "已离开战场，席位仍为你保留")
            else:
                self.show("playing", {"live": "战斗进行中", "offline": "连接中断，正在重连",
                          "alone": "另一席离线，6 秒后由电脑暂时接手",
                          "waiting": "本席已就位，等待另一席连接"}.get(value, "正在进入战场…"))

    async def run(self):
        self.show("home")
        folder = self.args.folder
        process = lan.launch(self.args, "lobby.gd", {"BW_LOBBY": folder.as_posix(),
            "BW_TEST": self.args.test or ""}, True)
        try:
            request = folder / "request.json"
            while process.poll() is None:
                if request.exists():
                    data = lan.read(request)
                    request.unlink()
                    await self.command(data)
                await self.update()
                await asyncio.sleep(.12)
        finally:
            await self.close()
            (folder / "stop").touch()


def main():
    base = Path(sys.executable).parent
    p = argparse.ArgumentParser()
    p.add_argument("--godot", type=Path, default=base / "Engine/Godot.exe")
    p.add_argument("--pack", type=Path, default=base / "Engine/BallWar.pck")
    p.add_argument("--folder", type=Path)
    p.add_argument("--test", choices=["host", "guest", "demo", "loop"])
    p.add_argument("--seed", type=int)
    args = p.parse_args()
    data = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "BallWarLAN"
    args.folder = (args.folder or data / uuid.uuid4().hex).resolve()
    args.folder.mkdir(parents=True)
    args.godot = args.godot.resolve(strict=True)
    args.pack = args.pack.resolve(strict=True)
    args.flash_rounds = args.port = 0
    args.probe = bool(args.test)
    with args.pack.open("rb") as stream:
        args.digest = hashlib.file_digest(stream, "sha256").hexdigest()
    asyncio.run(Lobby(args).run())


if __name__ == "__main__":
    main()
