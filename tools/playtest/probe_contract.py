"""Black-box two-seat probe for a fresh local host --probe session only."""
import asyncio
from pathlib import Path
import ssl
import sys
import lan


async def probe(folder):
    async def connect(f):
        t = lan.read(folder / f"seat{f}.json")
        assert t["host"] == "127.0.0.1" and t["protocol"] == lan.PROTOCOL
        ctx = ssl.create_default_context(cadata=t["certificate"])
        reader, writer = await asyncio.open_connection(t["host"], t["port"], ssl=ctx,
                            server_hostname="room.ballwar.test", limit=524288)
        writer.write(lan.encode([lan.PROTOCOL, t["token"]]))
        return reader, writer

    peers = {f: await connect(f) for f in lan.HUMANS}
    results = []
    try:
        next_command = 120
        async def step(state, cmd=None):
            nonlocal next_command
            while True:
                a, b = await asyncio.gather(*(lan.packet(r) for r, w in peers.values()))
                assert "error" not in a and "error" not in b
                for view in (a,b):
                    assert "mail" not in view["public"] and "private" not in view
                t = a["public"]["tick"]
                if not a["public"]["started"] or b["public"]["tick"] != t:
                    # The first peer can receive extra waiting frames.
                    while t < b["public"]["tick"]:
                        a = await lan.packet(peers[0][0])
                        t = a["public"]["tick"]
                    while t > b["public"]["tick"]:
                        b = await lan.packet(peers[2][0])
                    if not a["public"]["started"]:
                        continue
                if t % 60 < 6:
                    for _, w in peers.values():
                        w.write(lan.encode("ping"))
                if a["mail"]["phase"] != state or b["mail"]["phase"] != state:
                    continue
                if cmd:
                    if t < next_command:
                        continue
                    next_command = t + 18
                    f, kind = cmd
                    mail = (a if f==0 else b)["mail"]
                    if 4 not in mail["actions"].get(kind, []):
                        continue
                    peers[f][1].write(lan.encode([t, kind, 4, mail["rev"]]))
                    print(t, f, kind, flush=True)
                else:
                    print(t, state, a["mail"]["report"], a["mail"]["fired"], flush=True)
                    results.append((a["mail"],b["mail"]))
                return
        await step("idle",(0,"offer"))
        await step("pending",(2,"counter"))
        await step("pending",(0,"accept"))
        await step("result")
        await step("idle",(2,"sponsor"))
        await step("pending",(0,"accept"))
        await step("armed",(2,"betray"))
        await step("result")
        first, second = results
        assert first[0]["fired"] == 2 and first[0]["report"] == "双炮齐射"
        assert [s["spent"] for s in first] == [4,0]
        assert second[0]["traitor"] == 2 and second[0]["fired"] == 1
        assert [s["spent"] for s in second] == [0,2]
        print("PASS")
    finally:
        for _, w in peers.values():
            w.close()


async def main():
    async with asyncio.timeout(45):
        await probe(Path(sys.argv[1]))


if __name__ == "__main__":
    asyncio.run(main())
