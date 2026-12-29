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
        self.host = None
        self.job = None
        self.window = None
        self.game = None
        self.ticket = None
        self.status = {}
        self.ips = addresses()
        self.notice = ""
        self.connected = False
        self.local = None

    def show(self, page, message="", code=""):
        state = dict(page=page, message=message, code=code, ips=self.ips, owner=self.host is not None)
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
        env = dict(BW_TICKET=self.ticket.as_posix(), BW_CLOSE=(self.game.folder / "stop").as_posix(),
                   BW_STATUS=(client.folder / "connection").as_posix())
        if self.args.test:
            env["BW_PROBE"] = client.folder.as_posix()
        self.local = client.folder
        self.window = lan.launch(client, "lan_client.gd", env, True)

    async def close(self):
        if self.game:
            (self.game.folder / "stop").touch()
        if self.job:
            try:
                await self.job
            except (RuntimeError, OSError, ValueError):
                pass
        self.host = self.job = self.window = self.game = self.ticket = self.local = None
        self.connected = False
        self.show("home", self.notice)
        self.notice = ""

    async def command(self, request):
        cmd = request.get("action")
        if cmd == "leave":
            await self.close()
            return
        if cmd == "resume" and self.ticket:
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
        if self.job and self.job.done():
            if self.job.exception():
                self.notice = "房间未能正常运行，请检查网络或重新创建"
            elif (self.game.folder / "result.json").exists():
                if self.window and self.window.poll() is None:
                    self.show("finished", "战斗结束，战果已送达")
                    return
                self.notice = "对局已结束"
            await self.close()
            return
        if self.host:
            if not self.host.frame:
                return
            if self.game.action == "demo":
                self.show("playing", "本机双窗口练习中")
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
            if value in ("closed", "finished"):
                if self.window.poll() is not None:
                    self.notice = "对局已结束" if value == "finished" else "房主已关闭房间"
                    await self.close()
                else:
                    self.show("finished", "对局已结束" if value == "finished" else "房主已关闭房间")
            elif value == "timeout":
                if self.window.poll() is None:
                    self.show("playing", "主机无回应。关闭战场后可重试或离开。")
                else:
                    self.show("resume", "先确认房主仍在线，再尝试重新进入。")
            elif self.window.poll() is not None:
                self.show("resume", "已离开战场，席位仍为你保留")
            else:
                self.show("playing", {"live": "战斗进行中", "offline": "连接中断，正在重连"}.get(value, "正在进入战场…"))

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
