import asyncio
import json
from pathlib import Path
import ssl
import tempfile
from types import SimpleNamespace
import unittest

from lan import Room, address, certificate, encode, legal, PROTOCOL, view_for
from lan_flash import brief


def frame():
    seats = [dict(id=i, health=180, call="", last=-1, statement=-1, role="未明",
                  alive=True) for i in range(7)]
    return dict(public=dict(tick=200, seats=seats, gates=[-1, -1, -1]),
                private={"0": {"role": "君主", "options": {"focus": [-1, 2], "say": [-1, 7]}},
                         "2": {"role": "叛军", "options": {"focus": [-1, 0], "say": [-1, 0]}}},
                receipts=[], seed=123456789)


class Validation(unittest.TestCase):
    def test_current_legal_commands_only(self):
        view = view_for(frame(), 0, [0], None)
        self.assertTrue(legal(view, [200, "focus", 2]))
        self.assertTrue(legal(view, [80, "say", 7]))
        for msg in (None, "bad", [201, "focus", 2], [79, "focus", 2], [200, "focus", 0],
                    [200, "focus", 2.0], [200, "focus", -1], [200, "focus", 2, 2],
                    [200, "say", 2], [200, "other", 2], [True, "focus", 2]):
            self.assertFalse(legal(view, msg))

    def test_hidden_fields_not_in_other_view_or_model_brief(self):
        data = frame()
        view = view_for(data, 0, [0, 2], None)
        self.assertNotIn("叛军", json.dumps(view, ensure_ascii=False))
        self.assertNotIn("seed", view)
        view = view_for(data, 2, [0, 2], None)
        view["public"]["seats"][2].update(call="SENTINEL", name="SENTINEL")
        view["private"] = "SENTINEL"
        self.assertNotIn("SENTINEL", brief(view))
        self.assertNotIn("123456789", brief(view))

    def test_bind_scope(self):
        for ip in ("0.0.0.0", "8.8.8.8", "::", "localhost"):
            with self.assertRaises(ValueError):
                address(ip)
        self.assertEqual(address("192.168.1.2"), "192.168.1.2")


class Loopback(unittest.IsolatedAsyncioTestCase):
    async def test_admission_reconnection_and_no_duplicate_orders(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            room = Room(SimpleNamespace(folder=root, flash_rounds=0, digest="test"))
            ctx, cert = certificate(root)
            self.assertFalse((root / "room.pem").exists())
            trusted = ssl.create_default_context(cadata=cert)
            server = await asyncio.start_server(room.client, "127.0.0.1", 0, ssl=ctx)
            async with server:
                async def connect(token, scripts=room.scripts, pack="test", protocol=PROTOCOL):
                    rd, wr = await asyncio.open_connection("127.0.0.1", server.sockets[0].getsockname()[1],
                                                          ssl=trusted, server_hostname="room.ballwar.test")
                    wr.write(encode([protocol, token, scripts, pack]))
                    await wr.drain()
                    return rd, wr

                token = next(k for k, v in room.tokens.items() if v == 0)
                rd, wr = await connect(token, protocol="court-3")
                self.assertEqual(await asyncio.wait_for(rd.read(), 2), b"")
                wr.close()
                for mismatch in (dict(pack="different"), dict(scripts="different")):
                    rd, wr = await connect(token, **mismatch)
                    self.assertEqual(json.loads(await asyncio.wait_for(rd.readline(), 2)), {"incompatible": True})
                    wr.close()
                    self.assertNotIn(0, room.clients)
                for _ in range(2):
                    rd, wr = await connect(token)
                    for i in range(50):
                        if 0 in room.clients:
                            break
                        await asyncio.sleep(.01)
                    self.assertEqual(list(room.clients), [0])
                    for invalid in (token, "wrong"):
                        other, peer = await connect(invalid)
                        self.assertEqual(await asyncio.wait_for(other.read(), 2), b"")
                        peer.close()
                    self.assertIn(0, room.clients)
                    wr.close()
                    await wr.wait_closed()
                    for i in range(50):
                        if 0 not in room.clients:
                            break
                        await asyncio.sleep(.01)
                    self.assertNotIn(0, room.clients)
                room.started = True
                room.frame = frame()
                calls = []
                room.engine = SimpleNamespace(write=calls.append)
                self.assertTrue(room.order(0, [200, "focus", 2], "client"))
                self.assertFalse(room.order(0, [200, "focus", 2], "client"))
                self.assertEqual(len(calls), 1)
                self.assertEqual(json.loads(calls[0])["seat"], 0)
                room.frame["public"].update(finished=True, winners=[0, 3], result="王廷获胜")
                room.done.set()
                room.frame["private"]["2"]["mail"] = {"ledger": "other seat"}
                self.assertFalse(room.order(0, [200, "say", 7], "client"))
                rd, wr = await connect(token)
                replay = json.loads(await asyncio.wait_for(rd.readline(), 2))
                self.assertEqual(replay["public"]["winners"], [0, 3])
                self.assertNotIn("mail", replay)
                self.assertNotIn("private", replay)
                self.assertEqual(await asyncio.wait_for(rd.read(), 2), b"")
                wr.close()


if __name__ == "__main__":
    unittest.main()
