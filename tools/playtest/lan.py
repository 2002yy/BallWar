"""Two-seat Royal Court LAN lab. One trusted host simulates every shot."""
import argparse
import asyncio
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import secrets
import ssl
import subprocess
import time

from play import publish, read

HUMANS = (0, 2)
BOTS = (1, 5)
HERE = Path(__file__).resolve().parent
VERSION = "V14-15"
PROTOCOL = "court-4"
REDEEM = "redeem-4"
FINAL_GRACE = 30
DRIVERS = ("lobby.gd", "council.gd", "lan_client.gd", "lan_host.gd", "lan_treaty.gd",
           "lan_diplomacy.gd", "lan_mail.gd", "lan_intel.gd", "lan_result.gd", "lan_siege.gd",
           "lan_sound.gd", "lan_parley.gd", "lan_blast.gd", "lan_blast.gdshader", "lan_relief.gdshader")


def script_version(root=HERE):
    # Frozen Python logic is versioned by the release. GDScript is shipped
    # separately, so compare the actual drivers too, ignoring checkout EOL.
    digest = hashlib.sha256((VERSION + "/" + PROTOCOL).encode())
    for name in DRIVERS:
        source = (root / name).read_bytes().replace(b"\r\n", b"\n")
        digest.update(name.encode() + b"\0" + hashlib.sha256(source).digest())
    return digest.hexdigest()


MAIL = ("offer", "sponsor", "withdraw", "decline", "accept", "counter", "betray",
        "contact", "switch_side", "poach", "join_switch", "pass_switch",
        "truce", "aid", "recruit", "ratify", "pass_note", "recall_note")


def address(value):
    ip = ipaddress.IPv4Address(value)
    if str(ip) != "127.0.0.1" and not any(ip in ipaddress.ip_network(n) for n in
                                           ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")):
        raise ValueError("use loopback or a specific private LAN address")
    return str(ip)


def certificate(folder):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization as enc
    from cryptography.hazmat.primitives.asymmetric import rsa
    from datetime import datetime, timezone, timedelta

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, "room.ballwar.test")])
    now = datetime.now(timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(minutes=10)).not_valid_after(now + timedelta(days=1))
            .add_extension(x509.SubjectAlternativeName([x509.DNSName("room.ballwar.test")]), False)
            .add_extension(x509.BasicConstraints(ca=True, path_length=0), True)
            .sign(key, hashes.SHA256()))
    pem = cert.public_bytes(enc.Encoding.PEM)
    path = folder / "room.pem"
    password = secrets.token_bytes(24).hex().encode()
    try:
        path.write_bytes(pem + key.private_bytes(enc.Encoding.PEM, enc.PrivateFormat.PKCS8,
                                                 enc.BestAvailableEncryption(password)))
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(path, password=password)
    finally:
        path.unlink(missing_ok=True)
    return ctx, pem.decode()


def encode(value):
    return (json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n").encode()


async def packet(reader):
    line = await asyncio.wait_for(reader.readline(), 6)
    if not line.endswith(b"\n"):
        raise ConnectionError("end of stream")
    return json.loads(line)


def launch(args, driver, env, window=False):
    folder = args.folder
    profile = folder / "profile"
    profile.mkdir(exist_ok=True)
    settings = {k: v for k, v in os.environ.items() if not k.startswith(("BALLWAR_", "BW_"))}
    settings.update(APPDATA=profile.as_posix(), LOCALAPPDATA=profile.as_posix(),
                    XDG_DATA_HOME=profile.as_posix(), BALLWAR_COURT_STUDY="1",
                    BALLWAR_TRIAL_CARDS="1", BW_SCRIPTS=script_version(), **env)
    mode = ["--windowed", "--resolution", "1120x720"] if window else ["--headless"]
    audio = [] if driver == "lan_client.gd" and not env.get("BW_PROBE") else ["--audio-driver", "Dummy"]
    with (folder / "engine.log").open("wb") as log:
        return subprocess.Popen([args.godot, "--main-pack", args.pack, *mode, "--max-fps", "60",
                                 *audio, "--script", HERE / driver],
                                env=settings, cwd=folder, stdin=subprocess.DEVNULL, stdout=log,
                                stderr=log, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))


def view_for(frame, seat, connected, ack):
    return {"seat": seat, "public": frame["public"], **frame["private"][str(seat)],
            "online": sorted(connected), "ack": ack}


def legal(view, message):
    if not (isinstance(message, list) and len(message) in (3, 4) and type(message[0]) is int
            and 0 <= view["public"]["tick"] - message[0] <= 120
            and type(message[2]) is int and message[2] >= 0):
        return False
    kind, target = message[1:3]
    if kind in MAIL:
        mail = view.get("mail", {})
        return (len(message) == 4 and type(message[3]) is int and message[3] == mail.get("rev")
                and target in mail.get("actions", {}).get(kind, []))
    return len(message) == 3 and kind in ("focus", "say") and target in view["options"][kind]


def fallback(view):
    # Offline seats use only public evidence and their own role.
    role, board = view["role"], view["public"]
    if role == "野心家":
        return next((7+i for i, owner in enumerate(board["gates"]) if owner != view["seat"]), 7)
    if role == "叛军":
        return 0
    foes = [r["id"] for r in board["seats"] if r["last"] == 0 and r["remaining"] > 0]
    legal_targets = view["options"]["focus"]
    return next((f for f in foes + [7, 8, 9] if f in legal_targets), -1)


class Room:
    def __init__(self, args):
        self.args = args
        self.scripts = script_version()
        self.tokens = {secrets.token_hex(32): f for f in HUMANS}
        self.pipe_key = secrets.token_hex(32)
        self.admission = None
        self.engine = None
        self.frame = None
        self.clients = {}
        self.acks = {}
        self.absent = {}
        self.sent = {}
        self.seq = 0
        self.started = False
        self.ready = set()
        self.joined = set()
        self.launch_at = None
        self.rematch_code = ""
        self.recovery = {}
        self.done = asyncio.Event()
        self.jobs = {}
        self.windows = []
        self.budget = {f: args.flash_rounds for f in BOTS}
        self.due = {f: 60 for f in BOTS}
        self.plans = {}
        self.deadlines = {f: 600 for f in BOTS}

    def log(self, event, **fields):
        tick = self.frame["public"]["tick"] if self.frame else -1
        with (self.args.folder / "events.jsonl").open("ab") as output:
            output.write(encode(dict(event=event, tick=tick, **fields)))

    def view(self, seat):
        view = view_for(self.frame, seat, self.clients, self.acks.get(seat))
        now = time.monotonic()
        view["ready"] = sorted(self.ready)
        view["launch_ms"] = max(0, round((self.launch_at-now)*1000)) if self.launch_at else -1
        view["absence"] = max([0] + [int(now-at) for at in self.absent.values()])
        if seat in self.recovery:
            view["return_tick"] = self.recovery[seat]
        return view

    def reissue(self):
        # Once a seat has connected, even a disconnected player owns it.
        if not self.admission or self.started or 2 in self.joined or 2 in self.clients:
            return False
        if self.admission.claimed:
            old = next(key for key, f in self.tokens.items() if f == 2)
            del self.tokens[old]
            self.tokens[secrets.token_hex(32)] = 2
            self.admission.claimed = False
        self.admission.rotate()
        return True

    def check_launch(self, now):
        if self.started:
            return
        if set(self.clients) != set(HUMANS) or self.ready != set(HUMANS):
            self.launch_at = None
        elif self.launch_at is None:
            self.launch_at = now + 3
        elif now >= self.launch_at:
            self.started = True
            self.launch_at = None
            self.engine.write(encode("start"))
            self.log("start")

    def order(self, seat, msg, source):
        if not self.frame or not self.started or self.frame["public"].get("finished") or not legal(self.view(seat), msg):
            return False
        if msg[1] in MAIL and (source != "client" or seat not in HUMANS):
            return False
        if len(self.clients)!=2 and (msg[1] in ("join_switch", "truce", "aid", "recruit", "ratify") or
                                     (msg[1]=="switch_side" and msg[2] in HUMANS)):
            return False
        if (msg[1] in ("offer", "sponsor", "counter", "accept") and len(self.clients) != 2
                and self.view(seat)["mail"].get("peer", 2-seat) in HUMANS):
            return False
        key = (seat, msg[1])
        if key in self.sent:
            return False
        self.seq += 1
        self.sent[key] = (self.seq, source)
        self.engine.write(encode(dict(seat=seat, id=self.seq, kind=msg[1], target=msg[2],
                                      rev=msg[3] if len(msg)==4 else -1)))
        return True

    async def client(self, reader, writer):
        seat = None
        try:
            hello = await packet(reader)
            if isinstance(hello, list) and len(hello)==4 and hello[0]=="rematch-4":
                # The old guest can retrieve only a deliberately offered new invite.
                valid = (self.started and self.frame and self.frame["public"]["finished"]
                         and isinstance(hello[1], str) and self.tokens.get(hello[1]) == 2
                         and hello[2:] == [self.scripts, self.args.digest])
                writer.write(encode({"code": self.rematch_code if valid else ""}))
                await writer.drain()
                return
            if self.admission and isinstance(hello, list) and hello[:1] == [REDEEM]:
                key = next(k for k, v in self.tokens.items() if v == 2)
                reply = self.admission.redeem(hello, self.args.digest, self.scripts, key)
                writer.write(encode(reply))
                await writer.drain()
                return
            if not isinstance(hello, list) or len(hello) != 4 or hello[0] != PROTOCOL:
                return
            if hello[2:] != [self.scripts, self.args.digest]:
                writer.write(encode({"incompatible": True}))
                await writer.drain()
                return
            seat = self.tokens.get(hello[1]) if isinstance(hello[1], str) else None
            if seat is None or seat in self.clients:
                return
            if self.started and seat in self.absent and self.frame:
                self.recovery[seat] = self.frame["public"]["tick"]
            self.joined.add(seat)
            self.clients[seat] = writer
            self.absent.pop(seat, None)
            self.log("join", seat=seat)
            if self.frame and self.frame["public"]["finished"]:
                writer.write(encode(self.view(seat)))
                await writer.drain()
                self.log("final_replay", seat=seat)
                # Do not close TLS before the resumed renderer polls the frame.
                await asyncio.wait_for(reader.read(1), 1)
                return
            last = 0
            while not self.done.is_set():
                msg = await packet(reader)
                if msg == "ping":
                    continue
                if msg == "latency":
                    writer.write(encode({"pong": True}))
                    await writer.drain()
                    continue
                if time.monotonic() - last < .08:
                    writer.write(encode({"error": "操作过快，请稍后重试"}))
                    await writer.drain()
                    continue
                last = time.monotonic()
                if not self.started and msg in ("ready", "unready"):
                    if msg == "ready":
                        self.ready.add(seat)
                    else:
                        self.ready.discard(seat)
                        self.launch_at = None
                    self.log(msg, seat=seat)
                elif not self.order(seat, msg, "client"):
                    self.log("rejected", seat=seat)
                    writer.write(encode({"error": "指令已过期或目标不可用"}))
                await writer.drain()
        except (OSError, ValueError, TimeoutError, RecursionError):
            pass
        finally:
            if seat is not None and self.clients.get(seat) is writer:
                del self.clients[seat]
                self.ready.discard(seat)
                self.launch_at = None
                self.absent[seat] = time.monotonic()
                self.log("leave", seat=seat)
            writer.close()

    async def bot(self, seat, view):
        from lan_flash import decide
        try:
            target = await decide(view)
            if self.done.is_set():
                return
            tick = self.frame["public"]["tick"]
            age = tick - view["public"]["tick"]
            if age <= 2700 and target in view["options"]["focus"]:
                self.plans[seat] = (target, view["public"]["tick"])
                self.log("flash_response", seat=seat, age=age, target=target)
            else:
                self.log("expired", seat=seat)
        except (OSError, ValueError, TimeoutError) as exc:
            reason = str(exc) if str(exc) in ("incomplete", "provider", "invalid_format") else type(exc).__name__
            self.log("flash_unavailable", seat=seat, reason=reason)

    def auto(self, seat):
        view = self.view(seat)
        self.order(seat, [view["public"]["tick"], "focus", fallback(view)], "auto")

    def update(self):
        board = self.frame["public"]
        for f, seq, ok, tick, kind, target in self.frame["receipts"]:
            pending = self.sent.pop((f, kind))
            if pending[0] != seq:
                raise ValueError("receipt mismatch")
            self.acks[f] = [seq, ok, tick, kind, target]
            if kind not in MAIL:
                self.log("receipt", seat=f, id=seq, ok=ok, kind=kind, target=target, source=pending[1])
        for f, writer in list(self.clients.items()):
            if writer.is_closing() or writer.transport.get_write_buffer_size() > 262144:
                writer.close()
            else:
                writer.write(encode(self.view(f)))
        if board["finished"]:
            publish(self.args.folder / "result.json", board)
            self.log("finished", result=board["result"])
            return
        self.check_launch(time.monotonic())
        if not board["started"]:
            return
        tick = board["tick"]
        for f in HUMANS:
            if f in self.absent and time.monotonic() - self.absent[f] >= 6:
                if len(self.view(f)["options"]["focus"]) > 1:
                    self.auto(f)
        for f in BOTS:
            if not board["seats"][f]["alive"] or (f, "focus") in self.sent:
                continue
            view = self.view(f)
            # Request the next strategic choice during cooldown. No engine pause.
            if (self.budget[f] and tick >= self.due[f] and f not in self.plans
                    and (f not in self.jobs or self.jobs[f].done())):
                self.due[f] = tick + 960
                self.budget[f] -= 1
                self.log("flash_request", seat=f)
                choices = [r["id"] for r in board["seats"] if r["alive"] and r["id"] != f]
                self.jobs[f] = asyncio.create_task(self.bot(f, dict(view, options={"focus": choices + [7,8,9]})))
            if tick < self.deadlines[f] or len(view["options"]["focus"]) < 2:
                continue
            if f in self.plans:
                target, at = self.plans.pop(f)
                if tick-at <= 2880 and self.order(f, [tick, "focus", target], "flash"):
                    continue
                self.log("expired", seat=f)
            self.auto(f)

    async def simulation(self, reader, writer):
        try:
            if await packet(reader) != self.pipe_key or self.engine is not None:
                return
            self.engine = writer
            while True:
                self.frame = await packet(reader)
                self.update()
                if self.frame["public"]["finished"]:
                    for client in list(self.clients.values()):
                        try:
                            await asyncio.wait_for(client.drain(), 1)
                        except (OSError, TimeoutError):
                            pass
                    return
                await writer.drain()
        except (OSError, ValueError, TimeoutError):
            if writer is self.engine and not self.done.is_set() and not (self.args.folder / "stop").exists():
                self.log("lost_engine")
        finally:
            if writer is self.engine:
                self.done.set()
            writer.close()

    def demo_windows(self):
        from copy import copy
        for seat in HUMANS:
            local = copy(self.args)
            local.folder = self.args.folder / f"client{seat}"
            local.folder.mkdir()
            ticket = self.args.folder / f"seat{seat}.json"
            self.windows.append(launch(local, "lan_client.gd", dict(
                BW_TICKET=ticket.as_posix(), BW_TILE=str(HUMANS.index(seat)),
                BW_PROBE=local.folder.as_posix() if local.probe else "",
                BW_CLOSE=(self.args.folder / "stop").as_posix()), True))

    async def run(self):
        folder = self.args.folder
        tls, cert = certificate(folder)
        publish(folder / "session.json", dict(seed=self.args.seed or secrets.randbelow(2**50)+1,
                                               seats=sorted(HUMANS+BOTS), pack_sha256=self.args.digest))
        pipe = await asyncio.start_server(self.simulation, "127.0.0.1", 0, limit=524288)
        net = await asyncio.start_server(self.client, self.args.bind, self.args.port, ssl=tls,
                                         ssl_handshake_timeout=5, limit=1024)
        async with pipe, net:
            proc = launch(self.args, "lan_host.gd", dict(BW_PIPE=str(pipe.sockets[0].getsockname()[1]),
                          BW_KEY=self.pipe_key, BALLWAR_COUNCIL=folder.as_posix(),
                          BW_AUDIT="1" if self.args.probe else ""))
            try:
                for token, f in self.tokens.items():
                    publish(folder / f"seat{f}.json", dict(host=self.args.bind, port=net.sockets[0].getsockname()[1],
                            token=token, certificate=cert, protocol=PROTOCOL, pack=self.args.digest,
                            scripts=self.scripts))
                if self.args.action == "room":
                    from invite import Admission
                    self.admission = Admission(self.args.bind, net.sockets[0].getsockname()[1], cert)
                else:
                    print("Waiting for seat0 and seat2. Keep tickets private.", flush=True)
                start = time.monotonic()
                while not self.done.is_set():
                    # Godot may exit while the final frame is still being delivered.
                    # After authentication the simulation reader owns end-of-stream.
                    if not self.engine and (proc.poll() is not None or time.monotonic()-start > 45):
                        raise RuntimeError("engine stopped, inspect engine.log")
                    if self.args.action == "demo" and self.frame and not self.windows:
                        self.demo_windows()
                    if self.windows and all(w.poll() is not None for w in self.windows):
                        return
                    if (folder / "stop").exists():
                        return
                    await asyncio.sleep(.2)
                if not self.frame or not self.frame["public"]["finished"]:
                    raise RuntimeError("simulation interrupted, inspect engine.log")
                # Keep the TLS listener only. The simulation is over, and
                # authenticated reconnects can retrieve just their final view.
                if self.args.action == "room":
                    end = time.monotonic() + FINAL_GRACE
                    while time.monotonic() < end and not (folder / "stop").exists():
                        await asyncio.sleep(.2)
            finally:
                self.done.set()
                if self.windows and not (self.frame and self.frame["public"]["finished"]):
                    (folder / "stop").touch()
                for writer in list(self.clients.values()):
                    if not writer.is_closing() and not (self.frame and self.frame["public"]["finished"]):
                        writer.write(encode({"closed": True}))
                    writer.close()
                if self.engine and not self.engine.is_closing():
                    self.engine.write(encode("stop"))
                for task in self.jobs.values():
                    task.cancel()
                await asyncio.gather(*self.jobs.values(), return_exceptions=True)
                if proc.poll() is None:
                    try:
                        await asyncio.to_thread(proc.wait, timeout=3)
                    except subprocess.TimeoutExpired:
                        proc.terminate()
                        proc.wait(timeout=5)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", choices=["host", "join", "demo"])
    p.add_argument("folder", type=Path)
    p.add_argument("--godot", type=Path, required=True)
    p.add_argument("--pack", type=Path, required=True)
    p.add_argument("--bind", type=address, default="127.0.0.1")
    p.add_argument("--port", type=int, choices=range(65536), metavar="PORT", default=0)
    p.add_argument("--seed", type=int)
    p.add_argument("--flash-rounds", type=int, default=0, choices=range(0, 25))
    p.add_argument("--ticket", type=Path)
    p.add_argument("--probe", action="store_true", help="script two inputs, capture client frames")
    args = p.parse_args()
    args.folder = args.folder.resolve()
    args.godot = args.godot.resolve(strict=True)
    args.pack = args.pack.resolve(strict=True)
    with args.pack.open("rb") as stream:
        args.digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if args.action != "join":
        if args.action == "demo" and args.bind != "127.0.0.1":
            p.error("demo is local only")
        if args.seed is not None and not 0 < args.seed < 2**53:
            p.error("invalid seed")
        if args.flash_rounds:
            from lan_flash import preflight
            preflight()
        args.folder.mkdir(parents=True)
        asyncio.run(Room(args).run())
    else:
        if not args.ticket:
            p.error("join needs a private seat ticket")
        invite = read(args.ticket)
        if (invite.get("pack") != args.digest or invite.get("protocol") != PROTOCOL
                or invite.get("scripts") != script_version()):
            p.error("different pack, protocol or LAN scripts")
        address(invite["host"])
        args.folder.mkdir(parents=True, exist_ok=True)
        proc = launch(args, "lan_client.gd", dict(BW_TICKET=args.ticket.resolve().as_posix(),
                      BW_PROBE=args.folder.as_posix() if args.probe else ""), True)
        raise SystemExit(proc.wait())


if __name__ == "__main__":
    main()
