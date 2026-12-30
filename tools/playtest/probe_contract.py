"""Black-box two-seat probe for a fresh local host --probe session only."""
import argparse
import asyncio
from pathlib import Path
import ssl
import lan


async def probe(folder, target=4, switch=False, late=False):
    async def connect(f):
        t = lan.read(folder / f"seat{f}.json")
        assert t["host"] == "127.0.0.1" and t["protocol"] == lan.PROTOCOL
        ctx = ssl.create_default_context(cadata=t["certificate"])
        reader, writer = await asyncio.open_connection(t["host"], t["port"], ssl=ctx,
                            server_hostname="room.ballwar.test", limit=524288)
        writer.write(lan.encode([lan.PROTOCOL, t["token"], lan.script_version(), t["pack"]]))
        return reader, writer

    peers = {f: await connect(f) for f in lan.HUMANS}
    for _, writer in peers.values():
        writer.write(lan.encode("ready"))
    async def heartbeat():
        # Loading the headless match can take longer than the room's read
        # timeout. Real clients ping even before the first frame arrives.
        while True:
            await asyncio.sleep(1)
            for _, writer in peers.values():
                if not writer.is_closing():
                    writer.write(lan.encode("ping"))

    keepalive = asyncio.create_task(heartbeat())
    results = []
    try:
        if switch:
            await double_cross(peers, connect)
            return
        next_command = 120
        rejoined = False
        async def step(state, cmd=None, goal=target):
            nonlocal next_command, rejoined
            while True:
                a, b = await asyncio.gather(*(lan.packet(r) for r, w in peers.values()))
                assert "error" not in a and "error" not in b
                for view in (a,b):
                    assert "mail" not in view["public"] and "private" not in view
                    assert {"salvos", "ledger", "grudge"}.isdisjoint(view["public"])
                    assert "ledger" in view["mail"]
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
                assert a["mail"]["salvos"] == b["mail"]["salvos"]
                if state == "settled":
                    salvo = a["mail"]["salvos"][-1]
                    if salvo["sample"] < 0 or any(r["air"] for r in salvo["totals"].values()):
                        continue
                    assert salvo["sample"] == salvo["until"] == salvo["start"] + 600
                    for view in (a, b):
                        assert view["mail"]["ledger"]["honored"] == 1
                        assert view["mail"]["ledger"]["count"] >= 4
                    if salvo["traitor"] >= 0:
                        assert a["mail"]["broken"] == 0 and b["mail"]["broken"] == 1
                        assert "背弃了我" in a["mail"]["ledger"]["events"][0][1]
                        assert "我背弃" in b["mail"]["ledger"]["events"][0][1]
                    assert salvo["shots"] == results[-1][0]["salvos"][-1]["shots"]
                    assert set(salvo["totals"]) == ({"0", "2"} if salvo["traitor"] < 0 else {"2"})
                    for shot in salvo["shots"]:
                        row = salvo["totals"][str(shot["side"])]
                        assert row["rounds"] >= 1 and 0 <= row["held"] <= row["taken"]
                        if shot["kind"] == "wall":
                            assert row["wall"] >= shot["loss"]
                        if shot["kind"] == "turret":
                            key = "hp" if shot["subject"] == salvo["target"] else "other"
                            assert row[key] >= shot["loss"]
                    print(t, "settled", salvo["totals"], flush=True)
                    return a["mail"]["salvos"]
                if state=="armed" and a["mail"]["phase"]=="result":
                    raise AssertionError((t, "contract ended before betrayal", a["mail"]["report"]))
                if a["mail"]["phase"] != state or b["mail"]["phase"] != state:
                    continue
                if cmd:
                    if t < next_command:
                        continue
                    next_command = t + 18
                    f, kind = cmd
                    mail = (a if f==0 else b)["mail"]
                    if goal not in mail["actions"].get(kind, []):
                        continue
                    peers[f][1].write(lan.encode([t, kind, goal, mail["rev"]]))
                    print(t, f, kind, goal, flush=True)
                else:
                    salvo = a["mail"]["salvos"][-1]
                    if late and salvo["traitor"]==2 and not salvo["shots"]:
                        assert a["mail"]["fired"] == 0 and salvo["sample"] < 0
                        continue
                    if not rejoined:
                        # Wait until the host actually observes the disconnect.
                        peers[2][1].close()
                        while 2 in (await lan.packet(peers[0][0]))["online"]:
                            pass
                        peers[2] = await connect(2)
                        rejoined = True
                        print(t, "reconnect seat 2", flush=True)
                        continue
                    if any(s["kind"] == "flying" for s in salvo["shots"]):
                        continue
                    for s in salvo["shots"]:
                        assert s["kind"] in ("wall", "land", "turret", "expired")
                        assert s["serial"] > 0 and s["loss"] >= 0
                        if s["kind"] == "land":
                            assert s["cells"] > 0 and not s["loss"] and not s["destroyed"]
                    print(salvo, flush=True)
                    print(t, state, a["mail"]["report"], a["mail"]["fired"], flush=True)
                    results.append((a["mail"],b["mail"]))
                return
        await step("idle",(0,"offer"))
        await step("pending",(2,"counter"))
        await step("pending",(0,"accept"))
        await step("result")
        original = await step("settled")
        # With the longer preparation, target 4 can become invalid at tick
        # 2221, before focus recovers. Keep a separate target for this leg.
        await step("idle",(2,"sponsor"),1)
        await step("pending",(0,"accept"),1)
        # Give the guest time to decide. The fixed seed's next burst is near
        # tick 2734, outside the 3 s observation window if we defect at 2332.
        if not late:
            next_command = max(next_command, 2660)
        await step("armed",(2,"betray"),1)
        if late:
            rejoined = False
        await step("result")
        final = await step("settled")
        first, second = results
        assert first[0]["fired"] == 2 and first[0]["report"] == "双炮齐射"
        assert [s["spent"] for s in first] == [4,0]
        assert second[0]["traitor"] == 2 and second[0]["fired"] == (0 if late else 1)
        assert [s["spent"] for s in second] == [0,2]
        together, betrayal = final
        assert original == [together] and second[0]["salvos"][0] == together
        assert together["target"] == target and sorted(s["side"] for s in together["shots"]) == [0, 2]
        assert betrayal["target"] == 0 and [s["side"] for s in betrayal["shots"]] == [2]
        shot, = betrayal["shots"]
        assert shot["late"] is late
        if late:
            assert 180 < shot["delay"] < 600 and rejoined
            assert all(m["report"]=="前 3 秒未开火" for m in second)
        assert len({s["serial"] for s in together["shots"] + betrayal["shots"]}) == 3
        print("PASS")
    finally:
        keepalive.cancel()
        await asyncio.gather(keepalive, return_exceptions=True)
        for _, w in peers.values():
            w.close()


async def double_cross(peers, connect):
    """Replay a sealed invitation, reconnect its signer, then settle two different pairs."""
    async def frame(f, tick, phase=None):
        while True:
            msg = await lan.packet(peers[f][0])
            assert "error" not in msg and "private" not in msg and "mail" not in msg["public"]
            assert "ledger" not in msg["public"] and "ledger" in msg["mail"]
            if msg["public"]["tick"] >= tick and (not phase or msg["mail"]["phase"] == phase):
                return msg

    def send(msg, kind, target):
        order = [msg["public"]["tick"], kind, target, msg["mail"]["rev"]]
        assert lan.legal(msg, order), (kind, msg["mail"])
        peers[msg["seat"]][1].write(lan.encode(order))

    send(await frame(0, 180, "idle"), "offer", 4)
    send(await frame(2, 330, "pending"), "accept", 4)
    old = await frame(2, 340, "armed")
    send(await frame(0, 360, "armed"), "poach", 4)
    sealed = await frame(0, 390, "armed")
    assert sealed["mail"]["replacement"] == 4 and sealed["mail"]["fee"] == 1
    assert "密签" in sealed["mail"]["ledger"]["events"][0][1]
    assert (await frame(2, 390))["mail"] == old["mail"]
    peers[0][1].close()
    while 0 in (await frame(2, 390))["online"]:
        pass
    peers[0] = await connect(0)
    restored = await frame(0, 400, "armed")
    assert restored["mail"] == sealed["mail"]
    send(await frame(2, 450, "armed"), "switch_side", 5)
    other = await frame(2, 490, "armed")
    assert other["mail"]["replacement"] == 5 and other["mail"]["fee"] == 3
    assert (await frame(0, 490))["mail"] == sealed["mail"]
    due = sealed["mail"]["until"]
    assert due == other["mail"]["until"] and due - 330 >= 1200
    print("private before release, rejoined, due", due, flush=True)

    # Drain both live streams during the preparation period. A slow reader
    # would otherwise be disconnected before the other seat's report settles.
    results = await asyncio.gather(*(frame(f, due, "result") for f in lan.HUMANS))
    reports = await asyncio.gather(*(frame(f, due + 610) for f in lan.HUMANS))
    for (f, ally, price), result, settled in zip(((0, 4, 1), (2, 5, 3)), results, reports):
        assert result["mail"]["peer"] == ally and result["mail"]["spent"] == price
        assert result["mail"]["broken"] == 1 and result["mail"]["ledger"]["honored"] == 0
        assert "换约 ·" in result["mail"]["ledger"]["events"][0][1]
        assert result["seat"] == settled["seat"] == f
        row, = settled["mail"]["salvos"]
        assert row["members"] == [f, ally] and row["target"] == 2-f
        assert row["start"] == due and row["sample"] == due + 600
        assert set(row["totals"]) == {str(f), str(ally)}
        assert {shot["side"] for shot in row["shots"]} == {f, ally}
        print(f, price, row, flush=True)
    print("PASS")


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--target", type=int, choices=[1,3,4,5,6], default=4)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--switch", action="store_true")
    mode.add_argument("--late", action="store_true")
    args = parser.parse_args()
    async with asyncio.timeout(70):
        await probe(args.folder, args.target, args.switch, args.late)


if __name__ == "__main__":
    asyncio.run(main())
